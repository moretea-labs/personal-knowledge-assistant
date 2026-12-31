import Foundation

/// Hierarchical tree node derived from `LeafspanTagIndex.tags` (`#parent/child`).
public struct LeafspanTagTreeNode: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let fullPath: String
    public let segment: String
    public let depth: Int
    public let directCount: Int
    public let documentCount: Int
    public let children: [LeafspanTagTreeNode]

    public init(
        id: String,
        fullPath: String,
        segment: String,
        depth: Int,
        directCount: Int,
        documentCount: Int,
        children: [LeafspanTagTreeNode]
    ) {
        self.id = id
        self.fullPath = fullPath
        self.segment = segment
        self.depth = depth
        self.directCount = directCount
        self.documentCount = documentCount
        self.children = children
    }
}

/// Summary of a YAML frontmatter key across the workspace, with document count and sample values.
public struct LeafspanFrontmatterKeySummary: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let documentCount: Int
    public let sampleValues: [String]

    public init(key: String, documentCount: Int, sampleValues: [String]) {
        self.key = key
        self.documentCount = documentCount
        self.sampleValues = sampleValues
    }
}

extension LeafspanTagIndex {
    /// Builds a nested tag tree (`#project/subtask`) from `tags`.
    /// When `filter` is non-empty, keeps nodes matching `filter` as well as ancestor nodes
    /// needed to preserve hierarchy context.
    public func tagTree(matching filter: String? = nil) -> [LeafspanTagTreeNode] {
        guard !tags.isEmpty else { return [] }

        var summaryByID: [String: LeafspanTagSummary] = [:]
        var childrenByParent: [String: [String]] = [:]
        var rootIDs: [String] = []
        var seenRoot = Set<String>()
        var seenChild: [String: Set<String>] = [:]

        for summary in tags {
            summaryByID[summary.id] = summary
        }

        for summary in tags {
            let parts = summary.name.split(separator: "/")
            guard !parts.isEmpty else { continue }
            var currentDisplay = ""
            var parentKey: String? = nil
            for part in parts {
                currentDisplay = currentDisplay.isEmpty ? String(part) : "\(currentDisplay)/\(part)"
                let currentKey = currentDisplay.lowercased()
                if summaryByID[currentKey] == nil {
                    summaryByID[currentKey] = LeafspanTagSummary(
                        id: currentKey,
                        name: currentDisplay,
                        directCount: 0,
                        documentCount: summary.documentCount
                    )
                }
                if let parent = parentKey {
                    if seenChild[parent, default: []].insert(currentKey).inserted {
                        childrenByParent[parent, default: []].append(currentKey)
                    }
                } else if seenRoot.insert(currentKey).inserted {
                    rootIDs.append(currentKey)
                }
                parentKey = currentKey
            }
        }

        let needle: String? = {
            guard let raw = filter?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            let stripped = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
            return stripped.isEmpty ? nil : stripped
        }()

        func buildNode(_ key: String, depth: Int) -> LeafspanTagTreeNode? {
            guard let summary = summaryByID[key] else { return nil }
            let segment = summary.name.split(separator: "/").last.map(String.init) ?? summary.name
            let childKeys = childrenByParent[key] ?? []
            let builtChildren = childKeys
                .compactMap { buildNode($0, depth: depth + 1) }
                .sorted { lhs, rhs in
                    if lhs.documentCount != rhs.documentCount {
                        return lhs.documentCount > rhs.documentCount
                    }
                    return lhs.segment.localizedStandardCompare(rhs.segment) == .orderedAscending
                }

            if let needle {
                let selfMatches = summary.name.localizedCaseInsensitiveContains(needle)
                if !selfMatches && builtChildren.isEmpty {
                    return nil
                }
            }

            return LeafspanTagTreeNode(
                id: summary.id,
                fullPath: summary.name,
                segment: segment,
                depth: depth,
                directCount: summary.directCount,
                documentCount: summary.documentCount,
                children: builtChildren
            )
        }

        return rootIDs
            .compactMap { buildNode($0, depth: 0) }
            .sorted { lhs, rhs in
                if lhs.documentCount != rhs.documentCount {
                    return lhs.documentCount > rhs.documentCount
                }
                return lhs.segment.localizedStandardCompare(rhs.segment) == .orderedAscending
            }
    }

    /// Returns YAML frontmatter keys (excluding `tag`/`tags`) with document counts and top distinct values.
    public func frontmatterKeySummaries(maxSampleValues: Int = 8) -> [LeafspanFrontmatterKeySummary] {
        guard !frontmatterKeys.isEmpty else { return [] }
        var docCountByKey: [String: Int] = [:]
        var valueCountsByKey: [String: [String: Int]] = [:]

        for meta in documentsByPath.values {
            guard let fm = meta.frontmatter else { continue }
            for key in fm.orderedKeys {
                let lower = key.lowercased()
                guard lower != "tag" && lower != "tags" else { continue }
                let values = fm.values(forKey: lower)
                guard !values.isEmpty else { continue }
                docCountByKey[lower, default: 0] += 1
                var seenInDoc = Set<String>()
                for value in values {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, seenInDoc.insert(trimmed.lowercased()).inserted else { continue }
                    valueCountsByKey[lower, default: [:]][trimmed, default: 0] += 1
                }
            }
        }

        return frontmatterKeys.compactMap { key -> LeafspanFrontmatterKeySummary? in
            let lower = key.lowercased()
            guard let count = docCountByKey[lower], count > 0 else { return nil }
            let samples = (valueCountsByKey[lower] ?? [:])
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
                }
                .prefix(maxSampleValues)
                .map(\.key)
            return LeafspanFrontmatterKeySummary(key: lower, documentCount: count, sampleValues: samples)
        }
        .sorted { lhs, rhs in
            if lhs.documentCount != rhs.documentCount { return lhs.documentCount > rhs.documentCount }
            return lhs.key < rhs.key
        }
    }
}

/// Vault-wide tag lifecycle operation applied across YAML frontmatter and inline Markdown `#tag` tokens.
public enum LeafspanVaultTagOperation: Equatable, Sendable {
    case rename(from: String, to: String, includeChildren: Bool = true)
    case merge(from: String, into: String, includeChildren: Bool = true)
    case delete(tag: String, includeChildren: Bool = true)
}

public struct LeafspanVaultTagMutationFailure: Equatable, Sendable {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

public struct LeafspanVaultTagMutationReport: Equatable, Sendable {
    public let updatedPaths: [String]
    public let skippedCloudPaths: [String]
    public let failedFiles: [LeafspanVaultTagMutationFailure]

    public init(
        updatedPaths: [String],
        skippedCloudPaths: [String],
        failedFiles: [LeafspanVaultTagMutationFailure]
    ) {
        self.updatedPaths = updatedPaths
        self.skippedCloudPaths = skippedCloudPaths
        self.failedFiles = failedFiles
    }

    public var hasWarnings: Bool {
        !skippedCloudPaths.isEmpty || !failedFiles.isEmpty
    }

    public func summary(language: LeafspanStudyLanguage = .resolve()) -> String {
        let updated = updatedPaths.count
        let skipped = skippedCloudPaths.count
        let failed = failedFiles.count

        if skipped == 0 && failed == 0 {
            return language.localized(
                en: "Updated tags in \(updated) note(s).",
                zh: "已更新 \(updated) 篇笔记的标签。",
                ja: "\(updated) 件のノートのタグを更新しました。"
            )
        }
        var parts: [String] = [
            language.localized(
                en: "Updated \(updated) note(s)",
                zh: "已更新 \(updated) 篇",
                ja: "\(updated) 件を更新"
            )
        ]
        if skipped > 0 {
            parts.append(language.localized(
                en: "\(skipped) skipped (iCloud not downloaded)",
                zh: "跳过 \(skipped) 篇（iCloud 未下载）",
                ja: "\(skipped) 件をスキップ（iCloud 未ダウンロード）"
            ))
        }
        if failed > 0 {
            parts.append(language.localized(
                en: "\(failed) failed",
                zh: "\(failed) 篇失败",
                ja: "\(failed) 件が失敗"
            ))
        }
        return parts.joined(separator: " · ")
    }
}

/// Cloud-safe, coordinated vault-wide tag rename, merge, and delete engine.
/// Modifies canonical `.md` files directly via `LeafspanCoordinatedFileIO` without introducing any database.
public enum LeafspanVaultTagMutator {
    public struct TransformResult: Equatable, Sendable {
        public let markdown: String
        public let changed: Bool

        public init(markdown: String, changed: Bool) {
            self.markdown = markdown
            self.changed = changed
        }
    }

    /// Pure transformation of a single Markdown document for rename, merge, or delete.
    public static func transform(
        markdown: String,
        operation: LeafspanVaultTagOperation
    ) -> TransformResult {
        guard let spec = NormalizedOperation(operation) else {
            return TransformResult(markdown: markdown, changed: false)
        }

        let hasBOM = markdown.hasPrefix("\u{FEFF}")
        let source = hasBOM ? String(markdown.dropFirst()) : markdown
        let bomPrefix = hasBOM ? "\u{FEFF}" : ""
        let lineEnding = LeafspanLineEnding.detect(in: source)
        let normalizedInput = LeafspanLineEnding.normalizeToLF(source)

        var working = normalizedInput
        var changed = false

        // 1. Update YAML frontmatter tags only if frontmatter already has matching tags.
        let parsed = LeafspanTagAndFrontmatterParser.parse(markdown: working)
        if !parsed.frontmatterTags.isEmpty {
            let rewrittenFM = rewriteFrontmatterTags(parsed.frontmatterTags, spec: spec)
            if rewrittenFM != parsed.frontmatterTags {
                let updatedFM = LeafspanFrontmatterTagEditor.updatingTags(in: working, tags: rewrittenFM)
                if updatedFM != working {
                    working = updatedFM
                    changed = true
                }
            }
        }

        // 2. Update inline #tag tokens in Markdown body while skipping frontmatter, code, links, and hex colors.
        let (rewrittenBody, bodyChanged) = rewriteInlineTags(in: working, spec: spec)
        if bodyChanged {
            working = rewrittenBody
            changed = true
        }

        guard changed else {
            return TransformResult(markdown: markdown, changed: false)
        }
        let converted = LeafspanLineEnding.apply(lineEnding, to: working)
        return TransformResult(markdown: bomPrefix + converted, changed: true)
    }

    /// Applies a tag rename, merge, or delete across Markdown files in `root` using `NSFileCoordinator`.
    public static func apply(
        _ operation: LeafspanVaultTagOperation,
        in root: URL,
        candidatePaths: [String]? = nil,
        shouldInclude: (URL) -> Bool = { _ in true }
    ) -> LeafspanVaultTagMutationReport {
        guard NormalizedOperation(operation) != nil else {
            return LeafspanVaultTagMutationReport(updatedPaths: [], skippedCloudPaths: [], failedFiles: [])
        }

        let standardizedRoot = root.standardizedFileURL
        let canonicalRoot = standardizedRoot.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = normalizedFolderPrefix(standardizedRoot.path)
        let canonicalPrefix = normalizedFolderPrefix(canonicalRoot.path)

        let targets: [URL]
        if let candidatePaths {
            targets = candidatePaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        } else {
            let index = LeafspanTagIndex.build(root: standardizedRoot, shouldInclude: shouldInclude)
            let sourceTag: String
            let includeChildren: Bool
            switch operation {
            case .rename(let from, _, let children),
                 .merge(let from, _, let children):
                sourceTag = from
                includeChildren = children
            case .delete(let tag, let children):
                sourceTag = tag
                includeChildren = children
            }
            targets = index.paths(matchingTag: sourceTag, includeChildren: includeChildren)
                .sorted()
                .map { URL(fileURLWithPath: $0).standardizedFileURL }
        }

        var updatedPaths: [String] = []
        var skippedCloudPaths: [String] = []
        var failedFiles: [LeafspanVaultTagMutationFailure] = []

        for url in targets {
            let standardized = url.standardizedFileURL
            guard shouldInclude(standardized) else { continue }
            guard isContained(standardized, rootPrefix: rootPrefix, canonicalPrefix: canonicalPrefix) else {
                continue
            }
            if LeafspanPathSecurity.isSymbolicLink(at: standardized) {
                continue
            }
            if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: standardized) {
                skippedCloudPaths.append(standardized.path)
                continue
            }

            do {
                let rawData = try LeafspanCoordinatedFileIO.coordinatedRead(from: standardized)
                let decoded: LeafspanDecodedText
                switch LeafspanTextEncodingPolicy.decode(rawData) {
                case .success(let value):
                    decoded = value
                case .failure(let error):
                    failedFiles.append(LeafspanVaultTagMutationFailure(
                        path: standardized.path,
                        message: error.localizedDescription
                    ))
                    continue
                }

                let transformed = transform(markdown: decoded.textNormalizedLF, operation: operation)
                guard transformed.changed else { continue }

                let outputData = LeafspanTextEncodingPolicy.encode(
                    transformed.markdown,
                    preservingLineEnding: decoded.originalLineEnding,
                    encoding: decoded.encoding
                )
                try LeafspanCoordinatedFileIO.coordinatedWrite(outputData, to: standardized)
                updatedPaths.append(standardized.path)
            } catch {
                failedFiles.append(LeafspanVaultTagMutationFailure(
                    path: standardized.path,
                    message: error.localizedDescription
                ))
            }
        }

        return LeafspanVaultTagMutationReport(
            updatedPaths: updatedPaths,
            skippedCloudPaths: skippedCloudPaths,
            failedFiles: failedFiles
        )
    }

    /// Computes the updated selected tag after applying a vault tag mutation so
    /// renaming/merging a parent tag updates a selected child tag (`#parent/child` -> `#newParent/child`)
    /// and deleting a parent tag clears a selected child tag.
    public static func rewriteSelectedTag(
        _ selectedTag: String?,
        for operation: LeafspanVaultTagOperation
    ) -> String? {
        guard let selectedTag,
              let normSelected = LeafspanTagAndFrontmatterParser.normalizeTag(selectedTag),
              let spec = NormalizedOperation(operation) else {
            return selectedTag
        }
        switch spec.mapTag(normSelected) {
        case .unchanged:
            return selectedTag
        case .replace(let replacement):
            return replacement
        case .delete:
            return nil
        }
    }

    // MARK: - Internal Helpers

    private struct NormalizedOperation {
        let sourceLower: String
        let sourceSegmentsLower: [String]
        let target: String?
        let includeChildren: Bool
        let isMerge: Bool

        init?(_ op: LeafspanVaultTagOperation) {
            switch op {
            case .rename(let from, let to, let includeChildren):
                guard let normFrom = LeafspanTagAndFrontmatterParser.normalizeTag(from),
                      let normTo = LeafspanTagAndFrontmatterParser.normalizeTag(to),
                      normFrom.lowercased() != normTo.lowercased() else {
                    return nil
                }
                let lowerFrom = normFrom.lowercased()
                self.sourceLower = lowerFrom
                self.sourceSegmentsLower = lowerFrom.split(separator: "/").map(String.init)
                self.target = normTo
                self.includeChildren = includeChildren
                self.isMerge = false
            case .merge(let from, let into, let includeChildren):
                guard let normFrom = LeafspanTagAndFrontmatterParser.normalizeTag(from),
                      let normTo = LeafspanTagAndFrontmatterParser.normalizeTag(into),
                      normFrom.lowercased() != normTo.lowercased() else {
                    return nil
                }
                let lowerFrom = normFrom.lowercased()
                self.sourceLower = lowerFrom
                self.sourceSegmentsLower = lowerFrom.split(separator: "/").map(String.init)
                self.target = normTo
                self.includeChildren = includeChildren
                self.isMerge = true
            case .delete(let tag, let includeChildren):
                guard let normTag = LeafspanTagAndFrontmatterParser.normalizeTag(tag) else {
                    return nil
                }
                let lowerTag = normTag.lowercased()
                self.sourceLower = lowerTag
                self.sourceSegmentsLower = lowerTag.split(separator: "/").map(String.init)
                self.target = nil
                self.includeChildren = includeChildren
                self.isMerge = false
            }
        }

        func mapTag(_ candidate: String) -> TagReplacement {
            let lower = candidate.lowercased()
            if lower == sourceLower {
                if let target {
                    return .replace(target)
                }
                return .delete
            }
            if includeChildren {
                let candidateSegments = candidate.split(separator: "/", omittingEmptySubsequences: false)
                if candidateSegments.count > sourceSegmentsLower.count,
                   candidateSegments.prefix(sourceSegmentsLower.count).map({ $0.lowercased() }) == sourceSegmentsLower {
                    if let target {
                        let suffix = candidateSegments.dropFirst(sourceSegmentsLower.count).joined(separator: "/")
                        return .replace(target + "/" + suffix)
                    }
                    return .delete
                }
            }
            return .unchanged
        }
    }

    private enum TagReplacement {
        case unchanged
        case replace(String)
        case delete
    }

    private static func rewriteFrontmatterTags(_ existing: [String], spec: NormalizedOperation) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for tag in existing {
            switch spec.mapTag(tag) {
            case .unchanged:
                if seen.insert(tag.lowercased()).inserted {
                    result.append(tag)
                }
            case .replace(let replacement):
                if seen.insert(replacement.lowercased()).inserted {
                    result.append(replacement)
                }
            case .delete:
                continue
            }
        }
        return result
    }

    private static func rewriteInlineTags(in normalizedLF: String, spec: NormalizedOperation) -> (String, Bool) {
        let lines = normalizedLF.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var outLines = lines
        var anyChanged = false

        // Locate frontmatter line range so we never touch YAML lines here.
        var bodyStartLine = 0
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" {
            if let closeIndex = lines.dropFirst().firstIndex(where: {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return t == "---" || t == "..."
            }) {
                bodyStartLine = closeIndex + 1
            }
        }

        var inFence = false
        var fenceChar: Character = "`"
        var fenceLength = 0

        for lineIdx in bodyStartLine..<lines.count {
            let line = lines[lineIdx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if !inFence {
                if let fence = openingFence(trimmed) {
                    inFence = true
                    fenceChar = fence.char
                    fenceLength = fence.length
                    continue
                }
            } else {
                if isClosingFence(trimmed, char: fenceChar, minLength: fenceLength) {
                    inFence = false
                }
                continue
            }

            guard line.contains("#") else { continue }
            let (updatedLine, lineChanged) = rewriteInlineTagsInLine(line, spec: spec)
            if lineChanged {
                outLines[lineIdx] = updatedLine
                anyChanged = true
            }
        }

        return (anyChanged ? outLines.joined(separator: "\n") : normalizedLF, anyChanged)
    }

    private static func rewriteInlineTagsInLine(_ line: String, spec: NormalizedOperation) -> (String, Bool) {
        let chars = Array(line)
        let n = chars.count
        // Compute protected ranges (inline code, wikilinks, markdown link targets, autolinks, escaped chars).
        var isProtected = Array(repeating: false, count: n)
        var idx = 0
        while idx < n {
            if chars[idx] == "\\", idx + 1 < n {
                isProtected[idx] = true
                isProtected[idx + 1] = true
                idx += 2
                continue
            }
            if chars[idx] == "`", let end = skipInlineCodeSpan(in: chars, from: idx) {
                for k in idx..<end { isProtected[k] = true }
                idx = end
                continue
            }
            if chars[idx] == "[", idx + 1 < n, chars[idx + 1] == "[",
               let end = skipWikiLink(in: chars, from: idx) {
                for k in idx..<end { isProtected[k] = true }
                idx = end
                continue
            }
            if chars[idx] == "]", idx + 1 < n, chars[idx + 1] == "(",
               let end = skipMarkdownLinkTarget(in: chars, from: idx) {
                for k in idx..<end { isProtected[k] = true }
                idx = end
                continue
            }
            if chars[idx] == "<",
               hasCaseInsensitiveASCIIPrefix(chars, at: idx + 1, prefix: "http://")
                || hasCaseInsensitiveASCIIPrefix(chars, at: idx + 1, prefix: "https://"),
               let closeOffset = chars[(idx + 1)...].firstIndex(of: ">") {
                for k in idx...closeOffset { isProtected[k] = true }
                idx = closeOffset + 1
                continue
            }
            idx += 1
        }

        // Collect existing lowercased inline tags on this line so merge can avoid duplicating `#target #target`.
        var existingTagsOnLine = Set<String>()
        if spec.isMerge {
            var scan = 0
            while scan < n {
                if !isProtected[scan], chars[scan] == "#" {
                    if let (end, candidate) = parseTagToken(chars: chars, isProtected: isProtected, hashIndex: scan) {
                        existingTagsOnLine.insert(candidate.lowercased())
                        scan = end
                        continue
                    }
                }
                scan += 1
            }
        }

        var output = ""
        output.reserveCapacity(line.count)
        var changed = false
        var i = 0

        while i < n {
            if !isProtected[i], chars[i] == "#",
               let (end, candidate) = parseTagToken(chars: chars, isProtected: isProtected, hashIndex: i) {
                switch spec.mapTag(candidate) {
                case .unchanged:
                    output.append(contentsOf: chars[i..<end])
                case .replace(let replacement):
                    changed = true
                    if spec.isMerge && existingTagsOnLine.contains(replacement.lowercased()) {
                        // Drop duplicate tag cleanly when merging onto a line that already contains #target.
                        trimWhitespaceAroundDeletion(output: &output, chars: chars, nextIndex: &i, end: end)
                        continue
                    } else {
                        existingTagsOnLine.insert(replacement.lowercased())
                        output.append("#")
                        output.append(replacement)
                    }
                case .delete:
                    changed = true
                    trimWhitespaceAroundDeletion(output: &output, chars: chars, nextIndex: &i, end: end)
                    continue
                }
                i = end
                continue
            }
            output.append(chars[i])
            i += 1
        }

        return (output, changed)
    }

    private static func trimWhitespaceAroundDeletion(
        output: inout String,
        chars: [Character],
        nextIndex: inout Int,
        end: Int
    ) {
        let hadLeadingSpace = output.last == " " || output.last == "\t"
        let hasTrailingSpace = end < chars.count && (chars[end] == " " || chars[end] == "\t")
        if hadLeadingSpace && hasTrailingSpace {
            // Keep one space between surrounding words.
            nextIndex = end + 1
        } else if hadLeadingSpace && (end == chars.count || isTrailingPunctuation(chars[end])) {
            output.removeLast()
            nextIndex = end
        } else if !hadLeadingSpace && hasTrailingSpace && output.isEmpty {
            nextIndex = end + 1
        } else {
            nextIndex = end
        }
    }

    private static func isTrailingPunctuation(_ ch: Character) -> Bool {
        switch ch {
        case ".", ",", ";", ":", "!", "?", ")", "]", "}", "。", "，", "；", "：", "！", "？", "）", "】", "」":
            return true
        default:
            return false
        }
    }

    private static func parseTagToken(
        chars: [Character],
        isProtected: [Bool],
        hashIndex: Int
    ) -> (end: Int, candidate: String)? {
        let n = chars.count
        if hashIndex > 0 {
            guard let prevScalar = chars[hashIndex - 1].unicodeScalars.last,
                  isValidPrecedingBoundary(prevScalar) else {
                return nil
            }
        }
        guard hashIndex + 1 < n, !isProtected[hashIndex + 1] else { return nil }
        guard let startScalar = chars[hashIndex + 1].unicodeScalars.first,
              isValidTagStart(startScalar) else {
            return nil
        }

        var j = hashIndex + 1
        while j < n && !isProtected[j] && chars[j].unicodeScalars.allSatisfy(isValidTagScalar) {
            j += 1
        }
        guard j > hashIndex + 1 else { return nil }
        let raw = String(chars[(hashIndex + 1)..<j])
        guard let normalized = LeafspanTagAndFrontmatterParser.normalizeTag(raw) else {
            return nil
        }
        return (j, normalized)
    }

    private static func openingFence(_ trimmed: String) -> (char: Character, length: Int)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let length = trimmed.prefix(while: { $0 == first }).count
        guard length >= 3 else { return nil }
        return (first, length)
    }

    private static func isClosingFence(_ trimmed: String, char: Character, minLength: Int) -> Bool {
        guard trimmed.first == char else { return false }
        let length = trimmed.prefix(while: { $0 == char }).count
        guard length >= minLength else { return false }
        return trimmed.dropFirst(length).allSatisfy(\.isWhitespace)
    }

    private static func skipInlineCodeSpan(in chars: [Character], from start: Int) -> Int? {
        var tickCount = 0
        while start + tickCount < chars.count && chars[start + tickCount] == "`" {
            tickCount += 1
        }
        var search = start + tickCount
        while search < chars.count {
            if chars[search] == "`" {
                var endTicks = 0
                while search + endTicks < chars.count && chars[search + endTicks] == "`" {
                    endTicks += 1
                }
                if endTicks == tickCount { return search + endTicks }
                search += endTicks
            } else {
                search += 1
            }
        }
        return nil
    }

    private static func skipWikiLink(in chars: [Character], from start: Int) -> Int? {
        var j = start + 2
        while j < chars.count {
            if chars[j] == "\\", j + 1 < chars.count { j += 2; continue }
            if chars[j] == "[" && j + 1 < chars.count && chars[j + 1] == "[" { return nil }
            if chars[j] == "]" && j + 1 < chars.count && chars[j + 1] == "]" { return j + 2 }
            j += 1
        }
        return nil
    }

    private static func skipMarkdownLinkTarget(in chars: [Character], from start: Int) -> Int? {
        var depth = 1
        var j = start + 2
        while j < chars.count && depth > 0 {
            if chars[j] == "\\", j + 1 < chars.count { j += 2; continue }
            if chars[j] == "(" { depth += 1 }
            else if chars[j] == ")" { depth -= 1 }
            j += 1
        }
        return depth == 0 ? j : nil
    }

    private static func hasCaseInsensitiveASCIIPrefix(
        _ chars: [Character],
        at start: Int,
        prefix: StaticString
    ) -> Bool {
        let prefixBytes = prefix.utf8CodeUnitCount
        guard start + prefixBytes <= chars.count else { return false }
        return prefix.withUTF8Buffer { buf in
            for offset in 0..<prefixBytes {
                guard let ascii = chars[start + offset].asciiValue else { return false }
                let lower = (ascii >= 65 && ascii <= 90) ? ascii + 32 : ascii
                if lower != buf[offset] { return false }
            }
            return true
        }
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
        scalar == "_" || CharacterSet.letters.contains(scalar)
    }

    private static func isValidTagScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar == "-" || scalar == "/" || CharacterSet.alphanumerics.contains(scalar)
    }

    private static func normalizedFolderPrefix(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }

    private static func isContained(_ url: URL, rootPrefix: String, canonicalPrefix: String) -> Bool {
        let stdPath = url.standardizedFileURL.path
        if stdPath.hasPrefix(rootPrefix) { return true }
        let canonPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        return canonPath.hasPrefix(canonicalPrefix)
    }
}
