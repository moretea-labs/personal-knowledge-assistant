import Foundation

/// Pure-Foundation workspace path manipulation, cascade relocation helpers, and
/// collision-free filename utilities shared between macOS and iPad targets.
public enum LeafspanWorkspacePathUtilities: Sendable {
    private static func normalizedFolderPrefix(_ path: String) -> String {
        if path == "/" { return "/" }
        return path.hasSuffix("/") ? path : path + "/"
    }

    private static func pathAndPrefixCandidates(
        for url: URL,
        root: URL
    ) -> [(path: String, rootPath: String, rootPrefix: String)] {
        let stdPath = url.standardizedFileURL.path
        let stdRoot = root.standardizedFileURL.path
        var candidates = [(stdPath, stdRoot, normalizedFolderPrefix(stdRoot))]
        let canonicalPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
        if canonicalPath != stdPath || canonicalRoot != stdRoot {
            candidates.append((canonicalPath, canonicalRoot, normalizedFolderPrefix(canonicalRoot)))
        }
        return candidates
    }

    /// Returns true when both URLs resolve to the same standardized POSIX path,
    /// ignoring trailing-slash differences between directory and non-directory URLs.
    public static func isSamePath(_ lhs: URL?, _ rhs: URL?, resolveSymlinks: Bool = false) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        let lhsPath = resolveSymlinks
            ? lhs.standardizedFileURL.resolvingSymlinksInPath().path
            : lhs.standardizedFileURL.path
        let rhsPath = resolveSymlinks
            ? rhs.standardizedFileURL.resolvingSymlinksInPath().path
            : rhs.standardizedFileURL.path
        return lhsPath == rhsPath
    }

    public static func isContained(_ url: URL, in root: URL) -> Bool {
        if case .success = LeafspanPathSecurity.validateContainedURL(url, in: root, allowSymlinks: false) {
            return true
        }
        return false
    }

    public static func isDescendant(_ url: URL?, ofFolder folderURL: URL) -> Bool {
        guard let url else { return false }
        return pathAndPrefixCandidates(for: url, root: folderURL).contains { candidate in
            candidate.path != candidate.rootPath && candidate.path.hasPrefix(candidate.rootPrefix)
        }
    }

    public static func isSameOrDescendant(_ url: URL?, of scopeURL: URL) -> Bool {
        guard let url else { return false }
        return pathAndPrefixCandidates(for: url, root: scopeURL).contains { candidate in
            candidate.path == candidate.rootPath || candidate.path.hasPrefix(candidate.rootPrefix)
        }
    }

    public static func relativeLocator(for url: URL, in root: URL?) -> String? {
        guard let root else { return nil }
        for candidate in pathAndPrefixCandidates(for: url, root: root) where candidate.path.hasPrefix(candidate.rootPrefix) {
            let rel = String(candidate.path.dropFirst(candidate.rootPrefix.count))
            if !rel.isEmpty {
                return rel
            }
        }
        return nil
    }

    /// Rebase a URL when an item or folder moves/renames (`newRoot != nil`)
    /// or is deleted (`newRoot == nil`). Returns `url` unchanged if unrelated.
    public static func rebasedURL(for url: URL, oldRoot: URL, newRoot: URL?) -> URL? {
        let std = url.standardizedFileURL
        for candidate in pathAndPrefixCandidates(for: url, root: oldRoot) {
            if candidate.path == candidate.rootPath {
                return newRoot?.standardizedFileURL
            }
            if candidate.path.hasPrefix(candidate.rootPrefix) {
                guard let newRoot else { return nil }
                let rel = String(candidate.path.dropFirst(candidate.rootPrefix.count))
                return newRoot.standardizedFileURL.appendingPathComponent(rel)
            }
        }
        return std
    }

    /// Recursively rebase all nested `LeafspanDocument` URLs inside a renamed or moved folder.
    public static func rebasedSubtree(
        _ children: [LeafspanDocument],
        oldRoot: URL,
        newRoot: URL
    ) -> [LeafspanDocument] {
        children.map { child in
            let nextURL = rebasedURL(for: child.url, oldRoot: oldRoot, newRoot: newRoot) ?? child.url
            return LeafspanDocument(
                url: nextURL,
                kind: child.kind,
                children: rebasedSubtree(child.children, oldRoot: oldRoot, newRoot: newRoot),
                modifiedAt: child.modifiedAt
            )
        }
    }

    /// Rebase a filesystem path string across file/folder rename, move, or deletion.
    /// Returns `nil` if the path pointed to the deleted target or its descendant.
    public static func rebasedPath(_ path: String, oldRootPath: String, newRootPath: String?) -> String? {
        if path == oldRootPath {
            return newRootPath
        }
        let oldPrefix = normalizedFolderPrefix(oldRootPath)
        guard path.hasPrefix(oldPrefix) else { return path }
        guard let newRootPath else { return nil }
        let newPrefix = normalizedFolderPrefix(newRootPath)
        return newPrefix + String(path.dropFirst(oldPrefix.count))
    }

    /// Rebase a workspace-relative locator string (no leading slash) across rename/move/deletion.
    public static func rebasedLocator(_ locator: String, oldLocator: String, newLocator: String?) -> String? {
        if locator == oldLocator {
            return newLocator
        }
        let oldPrefix = oldLocator.hasSuffix("/") ? oldLocator : oldLocator + "/"
        guard locator.hasPrefix(oldPrefix) else { return locator }
        guard let newLocator else { return nil }
        let newPrefix = newLocator.hasSuffix("/") ? newLocator : newLocator + "/"
        return newPrefix + String(locator.dropFirst(oldPrefix.count))
    }

    /// Sanitize a user-entered document/folder title into a filesystem-safe single path component.
    public static func sanitizedPathComponent(_ rawTitle: String, fallback: String = "Untitled") -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? fallback : trimmed
        let replaced = base
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if replaced.isEmpty || replaced == "." || replaced == ".." {
            return fallback
        }
        return replaced
    }

    /// Compute the target filename for renaming while preserving the original extension
    /// cleanly even when the new name contains dots (e.g. `v1.2 Notes`).
    public static func sanitizedRenameFilename(
        _ rawTitle: String,
        originalFilename: String,
        isFolder: Bool
    ) -> String? {
        let cleaned = rawTitle
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != ".", cleaned != ".." else { return nil }
        if isFolder {
            return cleaned
        }
        let originalExt = (originalFilename as NSString).pathExtension
        if originalExt.isEmpty {
            return cleaned
        }
        let suffix = ".\(originalExt)"
        if cleaned.lowercased().hasSuffix(suffix.lowercased()) {
            let stem = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stem.isEmpty, stem != ".", stem != ".." else { return nil }
            return cleaned
        }
        return "\(cleaned).\(originalExt)"
    }

    private static func entryExists(atPath path: String, fileManager: FileManager) -> Bool {
        if fileManager.fileExists(atPath: path) {
            return true
        }
        // Treat dangling symlinks as occupied so callers never collide with or traverse them.
        if (try? fileManager.attributesOfItem(atPath: path)) != nil {
            return true
        }
        // Treat evicted iCloud placeholders (`.Name.ext.icloud`) as occupied so new,
        // duplicated, or imported items never collide with unmaterialized cloud files.
        let placeholder = LeafspanCloudFileInspector.hiddenICloudPlaceholderURL(for: URL(fileURLWithPath: path))
        return fileManager.fileExists(atPath: placeholder.path)
            || (try? fileManager.attributesOfItem(atPath: placeholder.path)) != nil
    }

    /// Generate a collision-free destination URL in `directory`.
    public static func uniqueDestinationURL(
        directory: URL,
        baseName: String,
        pathExtension: String?,
        fileManager: FileManager = .default
    ) -> URL {
        let safeBase = sanitizedPathComponent(baseName)
        let ext = pathExtension?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        func makeURL(_ stem: String) -> URL {
            ext.isEmpty
                ? directory.appendingPathComponent(stem)
                : directory.appendingPathComponent("\(stem).\(ext)")
        }
        var candidate = makeURL(safeBase)
        var suffix = 2
        while entryExists(atPath: candidate.path, fileManager: fileManager) {
            candidate = makeURL("\(safeBase) \(suffix)")
            suffix += 1
        }
        return candidate
    }

    /// Generate a collision-free duplicate destination alongside `sourceURL`.
    public static func uniqueDuplicateURL(
        for sourceURL: URL,
        copySuffix: String = "copy",
        fileManager: FileManager = .default
    ) -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let ext = sourceURL.pathExtension
        let stem = sanitizedPathComponent(
            sourceURL.deletingPathExtension().lastPathComponent,
            fallback: "Untitled"
        )
        func makeURL(_ name: String) -> URL {
            ext.isEmpty
                ? dir.appendingPathComponent(name)
                : dir.appendingPathComponent("\(name).\(ext)")
        }
        var candidate = makeURL("\(stem) \(copySuffix)")
        var suffix = 2
        while entryExists(atPath: candidate.path, fileManager: fileManager) {
            candidate = makeURL("\(stem) \(copySuffix) \(suffix)")
            suffix += 1
        }
        return candidate
    }
}

enum LeafspanMarkdownLinkExtractor {
    enum Token {
        case wikiLink(target: String)
        case markdownLink(label: String, destination: String)
        case webURL(String, label: String?)
    }

    static func tokens(in markdownContent: String) -> [Token] {
        let body = LeafspanLiveFrontmatterSummary.split(in: markdownContent).body
        let lines = LeafspanPreviewCodeFence.splitLinesNormalized(body)
        var result: [Token] = []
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
            scanLine(line, into: &result)
        }
        return result
    }

    static func localPath(fromRawTarget rawTarget: String) -> String? {
        let withoutAnchor = rawTarget.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? rawTarget
        let decoded = withoutAnchor.removingPercentEncoding ?? withoutAnchor
        let trimmed = decoded
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func isWebScheme(_ destination: String) -> Bool {
        let lower = destination.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    static func hasNonWebURIScheme(_ destination: String) -> Bool {
        guard let colon = destination.firstIndex(of: ":") else { return false }
        let scheme = destination[..<colon]
        guard let first = scheme.first, first.isLetter else { return false }
        guard scheme.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "." || $0 == "-" }) else {
            return false
        }
        return !isWebScheme(destination)
    }

    private static func scanLine(_ line: String, into tokens: inout [Token]) {
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]

            if ch == "\\" {
                let next = line.index(after: idx)
                idx = next < line.endIndex ? line.index(after: next) : next
                continue
            }

            if ch == "`" {
                if let afterCode = skipInlineCodeSpan(in: line, from: idx) {
                    idx = afterCode
                    continue
                }
                idx = line.index(after: idx)
                continue
            }

            // Wiki link: `[[...]]` or `![[...]]`
            let isWikiEmbed = ch == "!"
                && line.index(after: idx) < line.endIndex
                && line[line.index(after: idx)...].hasPrefix("[[")
            if isWikiEmbed || line[idx...].hasPrefix("[[") {
                let openEnd = line.index(idx, offsetBy: isWikiEmbed ? 3 : 2)
                if let closeRange = line.range(of: "]]", range: openEnd..<line.endIndex) {
                    let inner = String(line[openEnd..<closeRange.lowerBound])
                    let targetPart = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                        .first
                        .map(String.init) ?? inner
                    let cleaned = targetPart.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        tokens.append(.wikiLink(target: cleaned))
                    }
                    idx = closeRange.upperBound
                    continue
                }
            }

            // Standard Markdown link/image: `[label](dest)` or `![label](dest)`
            let isImageLink = ch == "!"
                && line.index(after: idx) < line.endIndex
                && line[line.index(after: idx)] == "["
            if isImageLink || ch == "[" {
                let bracketStart = isImageLink ? line.index(after: idx) : idx
                if let parsed = parseMarkdownLink(in: line, openBracket: bracketStart) {
                    if !parsed.destination.isEmpty {
                        if isWebScheme(parsed.destination) {
                            tokens.append(.webURL(parsed.destination, label: parsed.label))
                        } else if !parsed.destination.hasPrefix("#"), !hasNonWebURIScheme(parsed.destination) {
                            tokens.append(.markdownLink(label: parsed.label, destination: parsed.destination))
                        }
                    }
                    idx = parsed.label.contains("[") ? line.index(after: bracketStart) : parsed.endIndex
                    continue
                }
            }

            // Autolink: `<https://...>` or `<http://...>`
            if ch == "<", let autolink = parseAngleAutolink(in: line, from: idx) {
                tokens.append(.webURL(autolink.urlString, label: nil))
                idx = autolink.endIndex
                continue
            }

            // Bare web URL: `http://...` or `https://...`
            if (line[idx...].hasPrefix("http://") || line[idx...].hasPrefix("https://")),
               isBareWebBoundary(in: line, at: idx),
               let bare = parseBareWebURL(in: line, from: idx) {
                tokens.append(.webURL(bare.urlString, label: nil))
                idx = bare.endIndex
                continue
            }

            idx = line.index(after: idx)
        }
    }

    private static func skipInlineCodeSpan(in line: String, from start: String.Index) -> String.Index? {
        var openCount = 0
        var scan = start
        while scan < line.endIndex, line[scan] == "`" {
            openCount += 1
            scan = line.index(after: scan)
        }
        guard openCount > 0 else { return nil }
        while scan < line.endIndex {
            guard line[scan] == "`" else {
                scan = line.index(after: scan)
                continue
            }
            var runCount = 0
            while scan < line.endIndex, line[scan] == "`" {
                runCount += 1
                scan = line.index(after: scan)
            }
            if runCount == openCount {
                return scan
            }
        }
        return nil
    }

    private static func parseMarkdownLink(
        in line: String,
        openBracket: String.Index
    ) -> (label: String, destination: String, endIndex: String.Index)? {
        let labelStart = line.index(after: openBracket)
        if labelStart < line.endIndex, line[labelStart] == "[" {
            return nil
        }

        var cursor = labelStart
        var bracketDepth = 0
        var closeBracket: String.Index?
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == "\\" {
                let next = line.index(after: cursor)
                cursor = next < line.endIndex ? line.index(after: next) : next
                continue
            }
            if ch == "`", let afterCode = skipInlineCodeSpan(in: line, from: cursor) {
                cursor = afterCode
                continue
            }
            if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" {
                if bracketDepth == 0 {
                    closeBracket = cursor
                    break
                }
                bracketDepth -= 1
            }
            cursor = line.index(after: cursor)
        }

        guard let closeBracket else { return nil }
        let afterBracket = line.index(after: closeBracket)
        guard afterBracket < line.endIndex, line[afterBracket] == "(" else { return nil }

        let targetStart = line.index(after: afterBracket)
        guard let closeParen = LeafspanWorkspaceIndexParser.closingLinkParenIndex(in: line, from: targetStart) else {
            return nil
        }

        let label = String(line[labelStart..<closeBracket]).trimmingCharacters(in: .whitespaces)
        let rawBody = String(line[targetStart..<closeParen]).trimmingCharacters(in: .whitespaces)
        let destination = extractMarkdownDestination(from: rawBody)
        return (label, destination, line.index(after: closeParen))
    }

    private static func extractMarkdownDestination(from rawBody: String) -> String {
        guard !rawBody.isEmpty else { return "" }
        if rawBody.hasPrefix("<") {
            var cursor = rawBody.index(after: rawBody.startIndex)
            while cursor < rawBody.endIndex {
                let ch = rawBody[cursor]
                if ch == "\\" {
                    let next = rawBody.index(after: cursor)
                    cursor = next < rawBody.endIndex ? rawBody.index(after: next) : next
                    continue
                }
                if ch == ">" {
                    return String(rawBody[rawBody.index(after: rawBody.startIndex)..<cursor])
                        .trimmingCharacters(in: .whitespaces)
                }
                cursor = rawBody.index(after: cursor)
            }
        }
        if let spaceIdx = rawBody.firstIndex(where: { $0.isWhitespace }) {
            let rest = rawBody[spaceIdx...].drop(while: { $0.isWhitespace })
            guard let first = rest.first, first == "\"" || first == "'" || first == "(" else {
                return ""
            }
            return String(rawBody[..<spaceIdx])
        }
        return rawBody
    }

    private static func parseAngleAutolink(
        in line: String,
        from openAngle: String.Index
    ) -> (urlString: String, endIndex: String.Index)? {
        let contentStart = line.index(after: openAngle)
        guard line[contentStart...].hasPrefix("http://") || line[contentStart...].hasPrefix("https://") else {
            return nil
        }
        var cursor = contentStart
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == ">" {
                let urlString = String(line[contentStart..<cursor])
                return (urlString, line.index(after: cursor))
            }
            if ch.isWhitespace || ch == "<" {
                return nil
            }
            cursor = line.index(after: cursor)
        }
        return nil
    }

    private static func isBareWebBoundary(in line: String, at index: String.Index) -> Bool {
        guard index > line.startIndex else { return true }
        let prev = line[line.index(before: index)]
        return !["[", "\"", "'", "=", "/"].contains(prev) && !prev.isLetter && !prev.isNumber
    }

    private static func parseBareWebURL(
        in line: String,
        from start: String.Index
    ) -> (urlString: String, endIndex: String.Index)? {
        var cursor = start
        var parenDepth = 0
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch.isWhitespace || ch == "<" || ch == ">" || ch == "[" || ch == "]" || ch == "\"" || ch == "'" {
                break
            }
            if ch == "(" {
                parenDepth += 1
            } else if ch == ")" {
                if parenDepth == 0 {
                    break
                }
                parenDepth -= 1
            }
            cursor = line.index(after: cursor)
        }
        guard cursor > start else { return nil }
        return (String(line[start..<cursor]), cursor)
    }
}

/// Shared Markdown backlink matcher and asynchronous scanner.
public enum LeafspanBacklinkScanner: Sendable {
    public static func matches(markdownContent: String, target: LeafspanDocument) -> Bool {
        matches(markdownContent: markdownContent, target: target, sourceURL: nil)
    }

    static func matches(
        markdownContent: String,
        target: LeafspanDocument,
        sourceURL: URL?
    ) -> Bool {
        let targetCanonicalURL = target.url.standardizedFileURL.resolvingSymlinksInPath()
        let targetStdPath = targetCanonicalURL.path
        let targetFilenameLower = targetCanonicalURL.lastPathComponent.lowercased()
        let targetStemLower = targetCanonicalURL.deletingPathExtension().lastPathComponent.lowercased()
        let targetExtLower = targetCanonicalURL.pathExtension.lowercased()
        let targetWithoutExtLower = targetCanonicalURL.deletingPathExtension().path.lowercased()
        let targetStdPathLower = targetStdPath.lowercased()
        let sourceDir = sourceURL?.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent()

        let tokens = LeafspanMarkdownLinkExtractor.tokens(in: markdownContent)
        for token in tokens {
            let rawTarget: String
            switch token {
            case .wikiLink(let targetPath):
                rawTarget = targetPath
            case .markdownLink(_, let destination):
                rawTarget = destination
            case .webURL:
                continue
            }

            guard let cleaned = LeafspanMarkdownLinkExtractor.localPath(fromRawTarget: rawTarget) else {
                continue
            }
            if targetMatches(
                cleanedPath: cleaned,
                sourceDir: sourceDir,
                targetStdPathLower: targetStdPathLower,
                targetWithoutExtLower: targetWithoutExtLower,
                targetFilenameLower: targetFilenameLower,
                targetStemLower: targetStemLower,
                targetExtLower: targetExtLower
            ) {
                return true
            }
        }
        return false
    }

    private static func targetMatches(
        cleanedPath: String,
        sourceDir: URL?,
        targetStdPathLower: String,
        targetWithoutExtLower: String,
        targetFilenameLower: String,
        targetStemLower: String,
        targetExtLower: String
    ) -> Bool {
        let lower = cleanedPath.lowercased()
        let isExplicitRelative = lower.hasPrefix("./") || lower.hasPrefix("../")

        if let sourceDir {
            let resolved = URL(fileURLWithPath: cleanedPath, relativeTo: sourceDir)
                .standardizedFileURL
                .resolvingSymlinksInPath()
            let resolvedLower = resolved.path.lowercased()
            if resolvedLower == targetStdPathLower {
                return true
            }
            if ["md", "markdown", "leafnote", "pdf"].contains(targetExtLower),
               resolvedLower + ".\(targetExtLower)" == targetStdPathLower {
                return true
            }
            if isExplicitRelative {
                return false
            }
        }

        var normalized = lower
        while normalized.hasPrefix("./") { normalized.removeFirst(2) }
        while normalized.hasPrefix("/") { normalized.removeFirst() }
        guard !normalized.isEmpty else { return false }

        if normalized.contains("/") {
            let collapsed = URL(fileURLWithPath: "/\(normalized)").standardizedFileURL.path.lowercased()
            if targetStdPathLower.hasSuffix(collapsed) {
                return true
            }
            if ["md", "markdown", "leafnote", "pdf"].contains(targetExtLower),
               targetWithoutExtLower.hasSuffix(collapsed) {
                return true
            }
            return false
        }

        return normalized == targetFilenameLower || normalized == targetStemLower
    }

    public static func scan(
        target: LeafspanDocument,
        candidates: [LeafspanDocument],
        workspaceRoot: URL? = nil,
        maxCandidates: Int = 400,
        maxFileBytes: Int = 262_144,
        readContent: (@Sendable (URL) -> String?)? = nil
    ) async -> [LeafspanDocument] {
        let targetPath = target.url.standardizedFileURL.resolvingSymlinksInPath().path
        let filtered = Array(
            candidates
                .filter {
                    $0.kind == .markdown
                        && $0.url.standardizedFileURL.resolvingSymlinksInPath().path != targetPath
                }
                .prefix(maxCandidates)
        )

        return await Task.detached(priority: .utility) {
            var matches: [LeafspanDocument] = []
            for doc in filtered {
                guard !Task.isCancelled else { break }
                guard let content = LeafspanSearchFileAccess.readWorkspaceMarkdown(
                    at: doc.url,
                    workspaceRoot: workspaceRoot,
                    maxFileBytes: maxFileBytes,
                    customReader: readContent
                ) else {
                    continue
                }
                if Self.matches(markdownContent: content, target: target, sourceURL: doc.url) {
                    matches.append(doc)
                }
            }
            return matches
        }.value
    }
}

/// External web link extracted from a Markdown document.
public struct LeafspanWebOutlink: Hashable, Identifiable, Sendable {
    public let url: URL
    public let label: String
    public let host: String

    public var id: String { url.absoluteString }

    public init(url: URL, label: String? = nil) {
        self.url = url
        let resolvedHost = url.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? url.absoluteString
        self.host = resolvedHost
        let trimmedLabel = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = trimmedLabel.isEmpty ? resolvedHost : trimmedLabel
    }
}

/// Result of scanning outgoing workspace document links and external web links.
public struct LeafspanOutlinkScanResult: Sendable {
    public let documents: [LeafspanDocument]
    public let webLinks: [LeafspanWebOutlink]

    public init(documents: [LeafspanDocument] = [], webLinks: [LeafspanWebOutlink] = []) {
        self.documents = documents
        self.webLinks = webLinks
    }

    public var isEmpty: Bool {
        documents.isEmpty && webLinks.isEmpty
    }
}

/// Shared Markdown outgoing-link extractor and resolver (wikilinks, relative links, web URLs).
public enum LeafspanOutlinkScanner: Sendable {
    private struct CandidateIndex {
        private static let candidateExtensions = ["md", "markdown", "pdf", "leafnote"]

        let candidates: [LeafspanDocument]
        let byStandardPathLower: [String: LeafspanDocument]
        let byFilenameLower: [String: LeafspanDocument]
        let byStemLower: [String: LeafspanDocument]

        init(candidates: [LeafspanDocument], excludingSourcePath sourcePath: String) {
            var ordered: [LeafspanDocument] = []
            var paths: [String: LeafspanDocument] = [:]
            var filenames: [String: LeafspanDocument] = [:]
            var stems: [String: LeafspanDocument] = [:]

            for doc in candidates {
                let canonicalPath = doc.url.standardizedFileURL.resolvingSymlinksInPath().path
                guard canonicalPath != sourcePath else { continue }
                ordered.append(doc)
                let pathKey = canonicalPath.lowercased()
                if paths[pathKey] == nil {
                    paths[pathKey] = doc
                }
                let filenameKey = doc.url.lastPathComponent.lowercased()
                if filenames[filenameKey] == nil {
                    filenames[filenameKey] = doc
                }
                let stemKey = doc.url.deletingPathExtension().lastPathComponent.lowercased()
                if stems[stemKey] == nil {
                    stems[stemKey] = doc
                }
            }

            self.candidates = ordered
            self.byStandardPathLower = paths
            self.byFilenameLower = filenames
            self.byStemLower = stems
        }

        private func matchBaseOrWithExtensions(_ baseURL: URL) -> LeafspanDocument? {
            let baseLower = baseURL.path.lowercased()
            if let hit = byStandardPathLower[baseLower] {
                return hit
            }
            for ext in Self.candidateExtensions {
                let withExt = baseURL.appendingPathExtension(ext).standardizedFileURL
                if let hit = byStandardPathLower[withExt.path.lowercased()] {
                    return hit
                }
            }
            return nil
        }

        func resolveLocalTarget(_ rawTarget: String, sourceDir: URL, workspaceRoot: URL?) -> LeafspanDocument? {
            guard let trimmed = LeafspanMarkdownLinkExtractor.localPath(fromRawTarget: rawTarget) else {
                return nil
            }

            // 1. Relative to source document directory
            let relativeToSource = URL(fileURLWithPath: trimmed, relativeTo: sourceDir)
                .standardizedFileURL
                .resolvingSymlinksInPath()
            if let hit = matchBaseOrWithExtensions(relativeToSource) {
                return hit
            }

            // 2. Relative to workspace root
            if let workspaceRoot {
                let relRoot = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
                let relativeToRoot = URL(fileURLWithPath: relRoot, relativeTo: workspaceRoot)
                    .standardizedFileURL
                    .resolvingSymlinksInPath()
                if let hit = matchBaseOrWithExtensions(relativeToRoot) {
                    return hit
                }
            }

            // 3. Explicit path suffix match when root is unknown or nested path was given
            if trimmed.contains("/") {
                let normalized = trimmed
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    .lowercased()
                if workspaceRoot == nil, !normalized.isEmpty {
                    let suffix = "/\(normalized)"
                    if let hit = candidates.first(where: { doc in
                        let stdLower = doc.url.standardizedFileURL.path.lowercased()
                        if stdLower.hasSuffix(suffix) { return true }
                        let extLower = doc.url.pathExtension.lowercased()
                        return Self.candidateExtensions.contains(extLower)
                            && doc.url.deletingPathExtension().standardizedFileURL.path.lowercased().hasSuffix(suffix)
                    }) {
                        return hit
                    }
                }
                return nil
            }

            // 4. Single-component filename or stem fallback
            let lower = trimmed.lowercased()
            if let hit = byFilenameLower[lower] {
                return hit
            }
            let stem = (trimmed as NSString).deletingPathExtension.lowercased()
            return byStemLower[stem]
        }
    }

    private struct OutlinkAccumulator {
        let sourcePath: String
        var matchedDocs: [LeafspanDocument] = []
        var seenDocPaths: Set<String> = []
        var webLinks: [LeafspanWebOutlink] = []
        var seenWebURLs: Set<String> = []

        mutating func recordDoc(_ doc: LeafspanDocument) {
            let canonical = doc.url.standardizedFileURL.resolvingSymlinksInPath().path
            guard canonical != sourcePath, seenDocPaths.insert(canonical).inserted else { return }
            matchedDocs.append(doc)
        }

        mutating func recordWeb(_ raw: String, label: String? = nil) {
            var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while let last = cleaned.last, ".,;:!?".contains(last) {
                cleaned.removeLast()
            }
            guard let url = URL(string: cleaned),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }
            guard seenWebURLs.insert(url.absoluteString).inserted else { return }
            webLinks.append(LeafspanWebOutlink(url: url, label: label))
        }
    }

    public static func extract(
        from markdownContent: String,
        source: LeafspanDocument,
        candidates: [LeafspanDocument],
        workspaceRoot: URL? = nil
    ) -> LeafspanOutlinkScanResult {
        let sourceCanonical = source.url.standardizedFileURL.resolvingSymlinksInPath()
        let sourcePath = sourceCanonical.path
        let sourceDir = sourceCanonical.deletingLastPathComponent()
        let canonicalRoot = workspaceRoot?.standardizedFileURL.resolvingSymlinksInPath()
        let index = CandidateIndex(candidates: candidates, excludingSourcePath: sourcePath)
        var accumulator = OutlinkAccumulator(sourcePath: sourcePath)

        for token in LeafspanMarkdownLinkExtractor.tokens(in: markdownContent) {
            switch token {
            case .wikiLink(let target):
                if let doc = index.resolveLocalTarget(target, sourceDir: sourceDir, workspaceRoot: canonicalRoot) {
                    accumulator.recordDoc(doc)
                }
            case .markdownLink(let label, let destination):
                _ = label
                if let doc = index.resolveLocalTarget(destination, sourceDir: sourceDir, workspaceRoot: canonicalRoot) {
                    accumulator.recordDoc(doc)
                }
            case .webURL(let rawURL, let label):
                accumulator.recordWeb(rawURL, label: label)
            }
        }

        return LeafspanOutlinkScanResult(documents: accumulator.matchedDocs, webLinks: accumulator.webLinks)
    }

    public static func scan(
        source: LeafspanDocument,
        candidates: [LeafspanDocument],
        workspaceRoot: URL? = nil,
        maxFileBytes: Int = 524_288,
        readContent: (@Sendable (URL) -> String?)? = nil
    ) async -> LeafspanOutlinkScanResult {
        guard source.kind == .markdown else {
            return LeafspanOutlinkScanResult()
        }
        return await Task.detached(priority: .utility) {
            guard let content = LeafspanSearchFileAccess.readWorkspaceMarkdown(
                at: source.url,
                workspaceRoot: workspaceRoot,
                maxFileBytes: maxFileBytes,
                customReader: readContent
            ) else {
                return LeafspanOutlinkScanResult()
            }
            return Self.extract(
                from: content,
                source: source,
                candidates: candidates,
                workspaceRoot: workspaceRoot
            )
        }.value
    }
}

/// Shared handwritten `.leafnote` starter templates used across iPad and macOS.
public enum LeafspanHandwrittenStarterTemplate: String, CaseIterable, Identifiable, Sendable {
    case blank
    case flowchart
    case architecture
    case cornell

    public var id: String { rawValue }

    public struct Labels: Sendable {
        public var start: String
        public var process: String
        public var decision: String
        public var done: String
        public var retry: String
        public var yes: String
        public var no: String
        public var cuesAndQuestions: String
        public var notes: String
        public var summary: String

        public init(
            start: String = "Start",
            process: String = "Process",
            decision: String = "Decision",
            done: String = "Done",
            retry: String = "Retry",
            yes: String = "Yes",
            no: String = "No",
            cuesAndQuestions: String = "Cues & Questions",
            notes: String = "Notes",
            summary: String = "Summary"
        ) {
            self.start = start
            self.process = process
            self.decision = decision
            self.done = done
            self.retry = retry
            self.yes = yes
            self.no = no
            self.cuesAndQuestions = cuesAndQuestions
            self.notes = notes
            self.summary = summary
        }

        public static let english = Labels()

        public static let simplifiedChinese = Labels(
            start: "开始",
            process: "处理步骤",
            decision: "条件判断?",
            done: "完成",
            retry: "重试",
            yes: "是",
            no: "否",
            cuesAndQuestions: "线索与问题",
            notes: "笔记",
            summary: "总结"
        )

        public static let japanese = Labels(
            start: "開始",
            process: "処理ステップ",
            decision: "条件分岐?",
            done: "完了",
            retry: "再試行",
            yes: "はい",
            no: "いいえ",
            cuesAndQuestions: "キューと質問",
            notes: "ノート",
            summary: "まとめ"
        )

        public static func forLanguage(_ language: LeafspanStudyLanguage) -> Labels {
            switch language {
            case .english: return .english
            case .simplifiedChinese: return .simplifiedChinese
            case .japanese: return .japanese
            }
        }
    }

    public static func starterDiagram(
        for template: LeafspanHandwrittenStarterTemplate,
        pageID: LeafspanInkPageID,
        canvasSize: LeafspanInkCanvasSize,
        labels: Labels = .english
    ) -> (nodes: [LeafspanCanvasNode], connectors: [LeafspanCanvasConnector]) {
        let cx = canvasSize.width / 2
        let topY = canvasSize.height > 2000 ? (canvasSize.height / 2 - 220) : 180.0
        switch template {
        case .blank:
            return ([], [])
        case .flowchart:
            let n1 = LeafspanCanvasNode(
                pageID: pageID, shape: .rounded, title: labels.start,
                x: cx, y: topY, width: 148, height: 54,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            let n2 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: labels.process,
                x: cx, y: topY + 125, width: 176, height: 60,
                fillColorHex: "#EBF3FE", strokeColorHex: "#2E5C94"
            )
            let n3 = LeafspanCanvasNode(
                pageID: pageID, shape: .diamond, title: labels.decision,
                x: cx, y: topY + 265, width: 164, height: 100,
                fillColorHex: "#FEF4DC", strokeColorHex: "#B86B22"
            )
            let n4 = LeafspanCanvasNode(
                pageID: pageID, shape: .rounded, title: labels.done,
                x: cx - 140, y: topY + 415, width: 144, height: 54,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            let n5 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: labels.retry,
                x: cx + 140, y: topY + 415, width: 144, height: 54,
                fillColorHex: "#FCEAEA", strokeColorHex: "#C23B4B"
            )
            let conns = [
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n1.id, toNodeID: n2.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n2.id, toNodeID: n3.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n4.id, label: labels.yes, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n5.id, label: labels.no, style: .dashed),
            ]
            return ([n1, n2, n3, n4, n5], conns)
        case .architecture:
            let n1 = LeafspanCanvasNode(
                pageID: pageID, shape: .rounded, title: "Client App",
                x: cx, y: topY, width: 168, height: 56,
                fillColorHex: "#EBF3FE", strokeColorHex: "#2E5C94"
            )
            let n2 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: "API Gateway",
                x: cx, y: topY + 130, width: 184, height: 60,
                fillColorHex: "#F2ECFE", strokeColorHex: "#6853A6"
            )
            let n3 = LeafspanCanvasNode(
                pageID: pageID, shape: .rectangle, title: "Core Service",
                x: cx - 125, y: topY + 265, width: 168, height: 60,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            let n4 = LeafspanCanvasNode(
                pageID: pageID, shape: .ellipse, title: "Database",
                x: cx + 125, y: topY + 265, width: 152, height: 68,
                fillColorHex: "#FEF4DC", strokeColorHex: "#B86B22"
            )
            let conns = [
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n1.id, toNodeID: n2.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n2.id, toNodeID: n3.id, style: .curved),
                LeafspanCanvasConnector(pageID: pageID, fromNodeID: n3.id, toNodeID: n4.id, style: .straight),
            ]
            return ([n1, n2, n3, n4], conns)
        case .cornell:
            let leftX = max(140, cx - 220)
            let rightX = cx + 110
            let n1 = LeafspanCanvasNode(
                pageID: pageID, shape: .text, title: labels.cuesAndQuestions,
                x: leftX, y: topY, width: 180, height: 48,
                fillColorHex: "#FEF4DC", strokeColorHex: nil
            )
            let n2 = LeafspanCanvasNode(
                pageID: pageID, shape: .text, title: labels.notes,
                x: rightX, y: topY, width: 220, height: 48,
                fillColorHex: "#EBF3FE", strokeColorHex: nil
            )
            let n3 = LeafspanCanvasNode(
                pageID: pageID, shape: .sticky, title: labels.summary,
                x: cx, y: topY + 520, width: 320, height: 110,
                fillColorHex: "#E8F7EE", strokeColorHex: "#2E7D63"
            )
            return ([n1, n2, n3], [])
        }
    }
}
