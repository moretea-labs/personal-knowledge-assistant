import Foundation

/// Parsed YAML frontmatter metadata extracted from the top of a Markdown file.
/// Derived directly from local files — never backed by a hidden database.
public struct LeafspanFrontmatter: Equatable, Sendable {
    public let fields: [String: [String]]
    public let orderedKeys: [String]
    public let rawBlock: String

    public init(fields: [String: [String]], orderedKeys: [String], rawBlock: String) {
        self.fields = fields
        self.orderedKeys = orderedKeys
        self.rawBlock = rawBlock
    }

    public var title: String? { firstValue(forKey: "title") }
    public var status: String? { firstValue(forKey: "status") }
    public var date: String? { firstValue(forKey: "date") }

    public var aliases: [String] {
        var result: [String] = []
        result.append(contentsOf: values(forKey: "aliases"))
        result.append(contentsOf: values(forKey: "alias"))
        return result
    }

    public var tags: [String] {
        var result: [String] = []
        result.append(contentsOf: values(forKey: "tags"))
        result.append(contentsOf: values(forKey: "tag"))
        return result
    }

    public func firstValue(forKey key: String) -> String? {
        values(forKey: key).first
    }

    public func values(forKey key: String) -> [String] {
        fields[key.lowercased()] ?? []
    }
}

/// Derived tag and YAML frontmatter metadata for a single Markdown document.
public struct LeafspanDocumentMetadata: Equatable, Sendable {
    public let path: String
    public let frontmatter: LeafspanFrontmatter?
    public let frontmatterTags: [String]
    public let inlineTags: [String]
    public let allTags: [String]

    public init(
        path: String,
        frontmatter: LeafspanFrontmatter?,
        frontmatterTags: [String],
        inlineTags: [String],
        allTags: [String]
    ) {
        self.path = path
        self.frontmatter = frontmatter
        self.frontmatterTags = frontmatterTags
        self.inlineTags = inlineTags
        self.allTags = allTags
    }
}

/// Summary row for a single `#tag` in the derived workspace tag index.
public struct LeafspanTagSummary: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let directCount: Int
    public let documentCount: Int

    public init(id: String, name: String, directCount: Int, documentCount: Int) {
        self.id = id
        self.name = name
        self.directCount = directCount
        self.documentCount = documentCount
    }

    public var hashDisplay: String { "#\(name)" }
}

/// Frontmatter filter parsed from a `key:value` query token.
public struct LeafspanFrontmatterFilter: Equatable, Hashable, Sendable {
    public let key: String
    public let value: String?

    public init(key: String, value: String?) {
        self.key = key.lowercased()
        self.value = value
    }

    /// Parses `key:value`, `key:"quoted value"`, or `key:*`.
    /// Rejects URL schemes (`http:`, `https:`, `file:`, `mailto:`).
    public static func parse(_ raw: String) -> LeafspanFrontmatterFilter? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colonIndex = trimmed.firstIndex(of: ":") else { return nil }
        let rawKey = String(trimmed[..<colonIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawVal = String(trimmed[trimmed.index(after: colonIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawKey.isEmpty, !rawVal.isEmpty else { return nil }
        let lowerKey = rawKey.lowercased()
        if ["http", "https", "file", "mailto", "leafspan"].contains(lowerKey) {
            return nil
        }
        guard rawKey.unicodeScalars.allSatisfy({
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }) else {
            return nil
        }
        let unquoted = LeafspanTagAndFrontmatterParser.stripMatchingQuotes(rawVal)
        if unquoted == "*" {
            return LeafspanFrontmatterFilter(key: lowerKey, value: nil)
        }
        guard !unquoted.isEmpty else { return nil }
        return LeafspanFrontmatterFilter(key: lowerKey, value: unquoted)
    }
}

/// Pure parser for YAML frontmatter and inline `#tag` extraction in Markdown.
public enum LeafspanTagAndFrontmatterParser {
    private static let maxFrontmatterLines = 200
    private static let maxFrontmatterBytes = 32_768

    public static func parse(markdown: String, path: String = "") -> LeafspanDocumentMetadata {
        let (frontmatter, body) = extractFrontmatterAndBody(from: markdown)

        var seenFM = Set<String>()
        var fmTags: [String] = []
        if let frontmatter {
            for rawTag in frontmatter.tags {
                for candidate in splitTagCandidates(rawTag) {
                    if let normalized = normalizeTag(candidate) {
                        let key = normalized.lowercased()
                        if seenFM.insert(key).inserted {
                            fmTags.append(normalized)
                        }
                    }
                }
            }
        }

        let inlineTags = extractInlineTags(from: body)

        var seenAll = Set<String>()
        var allTags: [String] = []
        for tag in fmTags + inlineTags {
            let key = tag.lowercased()
            if seenAll.insert(key).inserted {
                allTags.append(tag)
            }
        }

        return LeafspanDocumentMetadata(
            path: path,
            frontmatter: frontmatter,
            frontmatterTags: fmTags,
            inlineTags: inlineTags,
            allTags: allTags
        )
    }

    public static func normalizeTag(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("#") {
            text.removeFirst()
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Collapse duplicate slashes and trim leading/trailing slashes.
        let segments = text
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !segments.isEmpty else { return nil }

        let joined = segments.joined(separator: "/")
        guard let firstScalar = joined.unicodeScalars.first, isValidTagStart(firstScalar) else {
            return nil
        }
        guard joined.unicodeScalars.allSatisfy(isValidTagScalar) else {
            return nil
        }
        if joined.hasSuffix("-") || joined.hasSuffix("/") {
            return nil
        }
        if isLikelyHexColor(joined) {
            return nil
        }
        return joined
    }

    // MARK: - Frontmatter Extraction

    private static func extractFrontmatterAndBody(from markdown: String) -> (LeafspanFrontmatter?, String) {
        var source = markdown
        if source.hasPrefix("\u{FEFF}") {
            source.removeFirst()
        }
        let lines = source.components(separatedBy: .newlines)
        guard let firstLine = lines.first,
              firstLine.trimmingCharacters(in: .whitespaces) == "---" else {
            return (nil, markdown)
        }

        var closingIndex: Int?
        var accumulatedBytes = 0
        let limit = min(lines.count, maxFrontmatterLines + 2)
        for idx in 1..<limit {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closingIndex = idx
                break
            }
            accumulatedBytes += line.utf8.count + 1
            if accumulatedBytes > maxFrontmatterBytes {
                return (nil, markdown)
            }
        }

        guard let endIdx = closingIndex else {
            return (nil, markdown)
        }

        let yamlLines = Array(lines[1..<endIdx])
        let rawBlock = yamlLines.joined(separator: "\n")
        let frontmatter = parseYAMLBlock(lines: yamlLines, rawBlock: rawBlock)
        let body = endIdx + 1 < lines.count ? lines[(endIdx + 1)...].joined(separator: "\n") : ""
        return (frontmatter, body)
    }

    private static func parseYAMLBlock(lines: [String], rawBlock: String) -> LeafspanFrontmatter {
        var fields: [String: [String]] = [:]
        var orderedKeys: [String] = []
        var activeListKey: String?

        func recordKey(_ key: String) {
            if !orderedKeys.contains(key) {
                orderedKeys.append(key)
            }
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            // Block sequence item under active key (e.g. `  - swift`).
            if let key = activeListKey,
               (rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t") || trimmed.hasPrefix("- ")),
               trimmed.hasPrefix("-") {
                let afterDash = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                let cleaned = stripMatchingQuotes(stripInlineYAMLComment(afterDash))
                if !cleaned.isEmpty {
                    fields[key, default: []].append(cleaned)
                }
                continue
            }

            activeListKey = nil

            guard let colonIdx = trimmed.firstIndex(of: ":") else {
                continue
            }
            let rawKey = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            guard !rawKey.isEmpty,
                  rawKey.unicodeScalars.allSatisfy({
                      CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" || $0 == " "
                  }) else {
                continue
            }
            let normalizedKey = rawKey.lowercased()
            let rawValue = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

            if rawValue.isEmpty {
                recordKey(normalizedKey)
                fields[normalizedKey, default: []] = fields[normalizedKey] ?? []
                activeListKey = normalizedKey
                continue
            }

            let uncommented = stripInlineYAMLComment(rawValue)
            if uncommented.hasPrefix("[") && uncommented.hasSuffix("]") {
                let inner = String(uncommented.dropFirst().dropLast())
                let items = splitFlowSequence(inner)
                recordKey(normalizedKey)
                fields[normalizedKey, default: []].append(contentsOf: items)
            } else {
                let scalar = stripMatchingQuotes(uncommented)
                if !scalar.isEmpty {
                    recordKey(normalizedKey)
                    fields[normalizedKey, default: []].append(scalar)
                }
            }
        }

        return LeafspanFrontmatter(fields: fields, orderedKeys: orderedKeys, rawBlock: rawBlock)
    }

    private static func splitFlowSequence(_ inner: String) -> [String] {
        var results: [String] = []
        var current = ""
        var quoteChar: Character?
        for ch in inner {
            if let activeQuote = quoteChar {
                if ch == activeQuote {
                    quoteChar = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                quoteChar = ch
            } else if ch == "," {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    results.append(trimmed)
                }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let trailing = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trailing.isEmpty {
            results.append(trailing)
        }
        return results
    }

    private static func splitTagCandidates(_ raw: String) -> [String] {
        if raw.contains(",") {
            return raw.split(separator: ",").map { String($0) }
        }
        // If scalar contains multiple whitespace-separated `#tag` tokens (e.g. `#swift #ios`).
        if raw.contains(" ") && raw.contains("#") {
            return raw.split(whereSeparator: { $0.isWhitespace }).map { String($0) }
        }
        return [raw]
    }

    private static func stripInlineYAMLComment(_ raw: String) -> String {
        var quoteChar: Character?
        var bracketDepth = 0
        var previousWasWhitespace = false
        for idx in raw.indices {
            let ch = raw[idx]
            if let activeQuote = quoteChar {
                if ch == activeQuote {
                    quoteChar = nil
                }
            } else if ch == "\"" || ch == "'" {
                quoteChar = ch
            } else if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" && bracketDepth > 0 {
                bracketDepth -= 1
            } else if ch == "#" && previousWasWhitespace && bracketDepth == 0 {
                let nextIdx = raw.index(after: idx)
                let nextIsSpaceOrEnd = nextIdx == raw.endIndex || raw[nextIdx].isWhitespace
                if nextIsSpaceOrEnd {
                    return String(raw[..<idx]).trimmingCharacters(in: .whitespaces)
                }
            }
            previousWasWhitespace = ch.isWhitespace
        }
        return raw.trimmingCharacters(in: .whitespaces)
    }

    static func stripMatchingQuotes(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return trimmed }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    // MARK: - Inline Tag Extraction

    private static func extractInlineTags(from body: String) -> [String] {
        var seen = Set<String>()
        var tags: [String] = []
        var activeFenceChar: Character?
        var activeFenceLength = 0

        let lines = body.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Track fenced code blocks (``` or ~~~).
            if let fence = detectCodeFence(in: trimmed) {
                if let currentChar = activeFenceChar {
                    if fence.char == currentChar && fence.length >= activeFenceLength {
                        activeFenceChar = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceLength = fence.length
                }
                continue
            }
            if activeFenceChar != nil {
                continue
            }

            let sanitized = stripInlineCodeAndLinkTargets(from: line)
            let scalars = Array(sanitized.unicodeScalars)
            var i = 0
            while i < scalars.count {
                if scalars[i] == "#" {
                    let validBefore = (i == 0) || isValidPrecedingBoundary(scalars[i - 1])
                    if validBefore {
                        var j = i + 1
                        while j < scalars.count && isValidTagScalar(scalars[j]) {
                            j += 1
                        }
                        if j > i + 1 {
                            let candidate = String(String.UnicodeScalarView(scalars[(i + 1)..<j]))
                            if let normalized = normalizeTag(candidate) {
                                let key = normalized.lowercased()
                                if seen.insert(key).inserted {
                                    tags.append(normalized)
                                }
                            }
                            i = j
                            continue
                        }
                    }
                }
                i += 1
            }
        }
        return tags
    }

    private static func detectCodeFence(in trimmedLine: String) -> (char: Character, length: Int)? {
        guard let first = trimmedLine.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmedLine {
            if ch == first {
                count += 1
            } else {
                break
            }
        }
        guard count >= 3 else { return nil }
        return (first, count)
    }

    /// Removes inline code spans (`...`), Markdown link destinations `](...)`, and autolinks `<http...>`.
    private static func stripInlineCodeAndLinkTargets(from line: String) -> String {
        let chars = Array(line)
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            // Inline code span.
            if chars[i] == "`" {
                var tickCount = 0
                while i + tickCount < chars.count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                var search = i + tickCount
                var closedAt: Int?
                while search < chars.count {
                    if chars[search] == "`" {
                        var endTicks = 0
                        while search + endTicks < chars.count && chars[search + endTicks] == "`" {
                            endTicks += 1
                        }
                        if endTicks == tickCount {
                            closedAt = search + endTicks
                            break
                        }
                        search += endTicks
                    } else {
                        search += 1
                    }
                }
                if let end = closedAt {
                    out.append(" ")
                    i = end
                    continue
                }
            }

            // Markdown link target `](...)`.
            if chars[i] == "]" && i + 1 < chars.count && chars[i + 1] == "(" {
                out.append("]")
                var depth = 1
                var j = i + 2
                while j < chars.count && depth > 0 {
                    if chars[j] == "(" { depth += 1 }
                    else if chars[j] == ")" { depth -= 1 }
                    j += 1
                }
                out.append(" ")
                i = j
                continue
            }

            // Autolink `<https://...>` or `<http://...>`.
            if chars[i] == "<" {
                let remaining = String(chars[(i + 1)...])
                if remaining.hasPrefix("http://") || remaining.hasPrefix("https://"),
                   let closeOffset = chars[(i + 1)...].firstIndex(of: ">") {
                    out.append(" ")
                    i = closeOffset + 1
                    continue
                }
            }

            out.append(chars[i])
            i += 1
        }
        return String(out)
    }

    private static func isValidPrecedingBoundary(_ scalar: Unicode.Scalar) -> Bool {
        if CharacterSet.whitespacesAndNewlines.contains(scalar) { return true }
        switch scalar {
        case "(", "[", "{", ",", ";", "（", "【", "「", "『", "，", "；", "、", "：", ":":
            return true
        default:
            return false
        }
    }

    private static func isValidTagStart(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "_" { return true }
        return CharacterSet.letters.contains(scalar)
    }

    private static func isValidTagScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "_" || scalar == "-" || scalar == "/" { return true }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    private static func isLikelyHexColor(_ candidate: String) -> Bool {
        let count = candidate.count
        guard count == 3 || count == 4 || count == 6 || count == 8 else { return false }
        let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        guard candidate.unicodeScalars.allSatisfy({ hexSet.contains($0) }) else { return false }
        // 3-char repeated hex shorthands like #fff, #eee, #ccc are always colors.
        if count == 3, let first = candidate.lowercased().first, candidate.lowercased().allSatisfy({ $0 == first }) {
            return true
        }
        // Require at least one digit OR all-uppercase hex so real words like `#bed`, `#ace`, `#cafe`, `#fade`, `#dead`
        // stay usable as tags unless written in uppercase hex or containing digits.
        let hasDigit = candidate.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        let isAllUpperHex = candidate == candidate.uppercased() && candidate != candidate.lowercased()
        return hasDigit || isAllUpperHex
    }
}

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

    /// Builds a derived index from local Markdown files inside `root`, honoring symlink containment and dataless checks.
    public static func build(
        from documents: [LeafspanDocument],
        root: URL,
        maxFiles: Int = 2000,
        maxBytesPerFile: Int = 512 * 1024
    ) -> LeafspanTagIndex {
        let rootPath = root.standardizedFileURL.path
        let canonicalRootPath = root.resolvingSymlinksInPath().standardizedFileURL.path

        var contentsByPath: [String: String] = [:]
        var inspected = 0

        func walk(_ list: [LeafspanDocument]) {
            for doc in list {
                guard inspected < maxFiles else { return }
                if doc.kind == .folder {
                    walk(doc.children)
                    continue
                }
                guard doc.kind == .markdown else { continue }
                let standardized = doc.url.standardizedFileURL
                guard let stamp = LeafspanSearchFileAccess.fileStampIfContained(
                    standardized,
                    inRootPath: rootPath,
                    canonicalRootPath: canonicalRootPath
                ) else {
                    continue
                }
                guard stamp.size > 0,
                      stamp.size <= Int64(maxBytesPerFile),
                      !LeafspanSearchFileAccess.isDataless(standardized) else {
                    continue
                }
                inspected += 1
                guard let data = try? Data(contentsOf: standardized, options: [.mappedIfSafe]),
                      let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                    continue
                }
                contentsByPath[standardized.path] = text
            }
        }

        walk(documents)
        return build(fromContentsByPath: contentsByPath)
    }

    /// Builds a derived index by enumerating local Markdown files directly under `root`.
    /// Skips hidden files/folders and package bundles (`.leafnote`, `.mindnode`, `.app`, `.git`)
    /// while enforcing symlink containment and dataless-file safety.
    public static func build(
        root: URL,
        maxFiles: Int = 2000,
        maxBytesPerFile: Int = 512 * 1024
    ) -> LeafspanTagIndex {
        let standardizedRoot = root.standardizedFileURL
        let rootPath = standardizedRoot.path
        let canonicalRootPath = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let fm = FileManager.default
        let skippedBundleExtensions: Set<String> = ["leafnote", "mindnode", "app", "xcworkspace", "xcodeproj"]

        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return .empty
        }

        var contentsByPath: [String: String] = [:]
        var inspected = 0

        for case let url as URL in enumerator {
            guard inspected < maxFiles else { break }
            let ext = url.pathExtension.lowercased()
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isDirectory == true {
                if skippedBundleExtensions.contains(ext) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard ext == "md" || ext == "markdown" else { continue }
            let standardized = url.standardizedFileURL
            guard let stamp = LeafspanSearchFileAccess.fileStampIfContained(
                standardized,
                inRootPath: rootPath,
                canonicalRootPath: canonicalRootPath
            ) else {
                continue
            }
            guard stamp.size > 0,
                  stamp.size <= Int64(maxBytesPerFile),
                  !LeafspanSearchFileAccess.isDataless(standardized) else {
                continue
            }
            inspected += 1
            guard let data = try? Data(contentsOf: standardized, options: [.mappedIfSafe]),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                continue
            }
            contentsByPath[standardized.path] = text
        }

        return build(fromContentsByPath: contentsByPath)
    }

    /// Pure in-memory builder from `[path: markdownContent]`.
    public static func build(fromContentsByPath contentsByPath: [String: String]) -> LeafspanTagIndex {
        var metadataByPath: [String: LeafspanDocumentMetadata] = [:]
        var displayNameByKey: [String: String] = [:]
        var directDocsByTag: [String: Set<String>] = [:]
        var hierarchicalDocsByTag: [String: Set<String>] = [:]
        var allKeys = Set<String>()

        for (path, content) in contentsByPath.sorted(by: { $0.key < $1.key }) {
            let meta = LeafspanTagAndFrontmatterParser.parse(markdown: content, path: path)
            metadataByPath[path] = meta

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
