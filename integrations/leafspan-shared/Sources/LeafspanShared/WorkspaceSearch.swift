import Foundation
import Darwin
import NaturalLanguage

/// Bounded, fingerprint-validated in-memory text cache for local workspace search.
/// Automatically evicts stale entries whose file stamp changed, entries exceeding TTL,
/// and entries belonging to files removed or moved out of a workspace.
public final class LeafspanWorkspaceSearchCache: @unchecked Sendable {
    public static let shared = LeafspanWorkspaceSearchCache()

    private struct Entry {
        let stamp: LeafspanSearchFileStamp
        let text: String
        let bytes: Int
        var lastAccessedAt: Date
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var currentTotalBytes: Int = 0
    private let maxEntries: Int
    private let maxTotalBytes: Int
    private let ttl: TimeInterval
    public private(set) var hits: Int = 0
    public private(set) var misses: Int = 0

    public init(
        maxEntries: Int = 2_000,
        maxTotalBytes: Int = 32 * 1024 * 1024,
        ttl: TimeInterval = 7 * 24 * 3600
    ) {
        self.maxEntries = max(1, maxEntries)
        self.maxTotalBytes = max(1024, maxTotalBytes)
        self.ttl = max(1, ttl)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    public var totalBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return currentTotalBytes
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        currentTotalBytes = 0
        hits = 0
        misses = 0
        lock.unlock()
    }

    public func invalidate(path: String) {
        let stdPath = URL(fileURLWithPath: path).standardizedFileURL.path
        lock.lock()
        if let removed = entries.removeValue(forKey: stdPath) {
            currentTotalBytes = max(0, currentTotalBytes - removed.bytes)
        }
        let leafnoteDescriptor = stdPath + "/document.json"
        if let removed = entries.removeValue(forKey: leafnoteDescriptor) {
            currentTotalBytes = max(0, currentTotalBytes - removed.bytes)
        }
        lock.unlock()
    }

    @discardableResult
    public func prune(underRoot rootPath: String, keepingPaths validPaths: Set<String>) -> Int {
        let standardizedRoot = URL(fileURLWithPath: rootPath).standardizedFileURL.path
        let prefix = standardizedRoot.hasSuffix("/") ? standardizedRoot : standardizedRoot + "/"
        lock.lock()
        defer { lock.unlock() }
        var removedCount = 0
        for key in Array(entries.keys) where key.hasPrefix(prefix) {
            let isDocumentAlive = validPaths.contains(key)
                || (key.hasSuffix("/document.json")
                    && validPaths.contains(String(key.dropLast("/document.json".count))))
            if !isDocumentAlive, let removed = entries.removeValue(forKey: key) {
                currentTotalBytes = max(0, currentTotalBytes - removed.bytes)
                removedCount += 1
            }
        }
        return removedCount
    }

    @discardableResult
    public func pruneExpired(now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return pruneExpiredLocked(now: now)
    }

    func cachedText(
        for path: String,
        matching stamp: LeafspanSearchFileStamp,
        now: Date = Date()
    ) -> (text: String, bytes: Int)? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[path] else {
            misses += 1
            return nil
        }
        if entry.stamp != stamp || now.timeIntervalSince(entry.lastAccessedAt) > ttl {
            entries.removeValue(forKey: path)
            currentTotalBytes = max(0, currentTotalBytes - entry.bytes)
            misses += 1
            return nil
        }
        entry.lastAccessedAt = now
        entries[path] = entry
        hits += 1
        return (entry.text, entry.bytes)
    }

    func store(
        text: String,
        bytes: Int,
        for path: String,
        stamp: LeafspanSearchFileStamp,
        now: Date = Date()
    ) {
        guard bytes >= 0, bytes <= maxTotalBytes else { return }
        lock.lock()
        defer { lock.unlock() }
        if let previous = entries.removeValue(forKey: path) {
            currentTotalBytes = max(0, currentTotalBytes - previous.bytes)
        }
        entries[path] = Entry(stamp: stamp, text: text, bytes: bytes, lastAccessedAt: now)
        currentTotalBytes += bytes
        if entries.count > maxEntries || currentTotalBytes > maxTotalBytes {
            _ = pruneExpiredLocked(now: now)
        }
        if entries.count > maxEntries || currentTotalBytes > maxTotalBytes {
            let sorted = entries.sorted { $0.value.lastAccessedAt < $1.value.lastAccessedAt }
            for (key, value) in sorted {
                guard entries.count > maxEntries || currentTotalBytes > maxTotalBytes else { break }
                entries.removeValue(forKey: key)
                currentTotalBytes = max(0, currentTotalBytes - value.bytes)
            }
        }
    }

    private func pruneExpiredLocked(now: Date) -> Int {
        var removedCount = 0
        for (key, entry) in entries where now.timeIntervalSince(entry.lastAccessedAt) > ttl {
            entries.removeValue(forKey: key)
            currentTotalBytes = max(0, currentTotalBytes - entry.bytes)
            removedCount += 1
        }
        return removedCount
    }
}

/// An on-demand read of the existing workspace directory projection. No database,
/// background hydration, or second document authority is introduced.
public enum LeafspanWorkspaceSearch {
    public struct Coverage: Sendable {
        public var readFiles: Int
        public var skippedFiles: Int
        public var limited: Bool

        public init(readFiles: Int = 0, skippedFiles: Int = 0, limited: Bool = false) {
            self.readFiles = readFiles
            self.skippedFiles = skippedFiles
            self.limited = limited
        }
    }

    public struct Result: Sendable {
        public var hits: [LeafspanSearchHit]
        public var coverage: Coverage

        public init(hits: [LeafspanSearchHit] = [], coverage: Coverage = Coverage()) {
            self.hits = hits
            self.coverage = coverage
        }
    }

    public struct Limits: Sendable {
        public var files: Int
        public var bytesPerFile: Int
        public var totalBytes: Int
        public var results: Int

        public init(
            files: Int = 2_000,
            bytesPerFile: Int = 512 * 1_024,
            totalBytes: Int = 32 * 1_024 * 1_024,
            results: Int = 50
        ) {
            self.files = files
            self.bytesPerFile = bytesPerFile
            self.totalBytes = totalBytes
            self.results = results
        }
    }

    public static func search(
        entries: [LeafspanSearchEntry], root: URL, query: String,
        draftURL: URL? = nil, draft: String? = nil,
        searchBodies: Bool = true, limits: Limits = Limits(),
        cache: LeafspanWorkspaceSearchCache? = nil
    ) -> Result {
        let rawTerms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let terms: [String] = {
            if LeafspanChineseTokenizer.containsHan(query) {
                let segmented = LeafspanChineseTokenizer.tokenize(query, includeBigramsForCompoundHan: false)
                if !segmented.isEmpty { return segmented }
            }
            return rawTerms
        }()
        guard !terms.isEmpty, limits.results > 0 else { return Result() }
        let rootPath = root.standardizedFileURL.path
        let canonicalRootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let rootPathPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let rootPathPrefixLength = rootPathPrefix.count
        let foldedRootPath = fold(rootPath)
        let foldedFolderPrefix = foldedRootPath.hasSuffix("/") ? foldedRootPath : foldedRootPath + "/"
        let foldedQuery = fold(query)
        let foldedTerms = terms.map(fold)
        let fuzzyQueryTerms = terms.map(fuzzyQueryCharacters)
        // Normalize the query once. NaturalLanguage tokenization and pinyin
        // transforms are substantially more expensive than literal path checks.
        let queryTransliteration = queryTransliterationKey(query)
        let canMatchPinyin = queryTransliteration.value.count >= 4
        let rootTransliterationLength = canMatchPinyin
            ? queryTransliterationKey(rootPath).value.count
            : 0
        var result = Result()
        var ranked: [(hit: LeafspanSearchHit, rank: Int, order: Int)] = []
        var remainingBytes = max(0, limits.totalBytes)
        var attemptedFiles = 0

        for (order, entry) in entries.enumerated() {
            if Task.isCancelled { break }
            let item = entry.item
            let itemPath = item.id
            guard itemPath.hasPrefix(rootPathPrefix) else { continue }
            let path = String(itemPath.dropFirst(rootPathPrefixLength))
            // Quick Open already owns normalized folder/name keys for this exact
            // workspace snapshot. Reuse them rather than case/diacritic-folding
            // every path and filename again on each search keystroke.
            let foldedPath: String
            if entry.foldedFolder == foldedRootPath {
                foldedPath = entry.foldedName
            } else if entry.foldedFolder.hasPrefix(foldedFolderPrefix) {
                let relativeFolder = entry.foldedFolder.dropFirst(foldedFolderPrefix.count)
                foldedPath = relativeFolder.isEmpty
                    ? entry.foldedName
                    : String(relativeFolder) + "/" + entry.foldedName
            } else {
                foldedPath = fold(path)
            }
            let rawPathTerms = foldedTerms.allSatisfy { foldedPath.contains($0) }
            var pathFuzzyTokens: [[Character]]?
            let fuzzyPathTerms = terms.indices.allSatisfy { index in
                guard !foldedPath.contains(foldedTerms[index]) else { return true }
                guard let query = fuzzyQueryTerms[index] else { return false }
                if pathFuzzyTokens == nil {
                    pathFuzzyTokens = fuzzyTokens(in: path)
                }
                return fuzzyContains(pathFuzzyTokens ?? [], query: query)
            }
            let pathPinyinMatch = canMatchPinyin && !rawPathTerms
                && matchesTransliteration(
                    entry.pathTransliterationKey,
                    query: queryTransliteration,
                    minimumTokenStart: rootTransliterationLength
                )
            let nameMatch = fuzzyPathTerms || pathPinyinMatch
            var content: String?
            var containmentValidated = false
            let isLeafnote = item.url.pathExtension.lowercased() == "leafnote"
            if searchBodies, !nameMatch, (item.isMarkdown || isLeafnote) {
                guard let itemStamp = LeafspanSearchFileAccess.fileStampIfContained(
                    item.url, inRootPath: rootPath, canonicalRootPath: canonicalRootPath
                ) else { continue }
                containmentValidated = true
                if item.isMarkdown, item.url == draftURL, let draft {
                    content = draft
                } else if isLeafnote {
                    let descriptorURL = item.url.appendingPathComponent("document.json", isDirectory: false)
                    let descriptorPath = descriptorURL.standardizedFileURL.path
                    if LeafspanSearchFileAccess.isDataless(descriptorURL) {
                        result.coverage.skippedFiles += 1
                    } else if attemptedFiles >= limits.files || remainingBytes <= 0 {
                        result.coverage.limited = true
                        result.coverage.skippedFiles += 1
                    } else if let descriptorStamp = LeafspanSearchFileAccess.fileStampIfContained(
                        descriptorURL, inRootPath: rootPath, canonicalRootPath: canonicalRootPath
                    ) {
                        attemptedFiles += 1
                        let budget = min(max(0, limits.bytesPerFile), remainingBytes)
                        if let cached = cache?.cachedText(for: descriptorPath, matching: descriptorStamp),
                           cached.bytes <= budget {
                            remainingBytes -= cached.bytes
                            result.coverage.readFiles += 1
                            content = cached.text
                        } else if let read = readLeafnoteSearchableText(descriptorURL, maxBytes: budget) {
                            remainingBytes -= read.bytes
                            result.coverage.readFiles += 1
                            content = read.text
                            cache?.store(
                                text: read.text,
                                bytes: read.bytes,
                                for: descriptorPath,
                                stamp: descriptorStamp
                            )
                        } else {
                            result.coverage.skippedFiles += 1
                        }
                    } else {
                        result.coverage.skippedFiles += 1
                    }
                } else if LeafspanSearchFileAccess.isDataless(item.url) {
                    result.coverage.skippedFiles += 1
                } else if attemptedFiles >= limits.files || remainingBytes <= 0 {
                    result.coverage.limited = true
                    result.coverage.skippedFiles += 1
                } else {
                    attemptedFiles += 1
                    let budget = min(max(0, limits.bytesPerFile), remainingBytes)
                    let itemStdPath = item.url.standardizedFileURL.path
                    if let cached = cache?.cachedText(for: itemStdPath, matching: itemStamp),
                       cached.bytes <= budget {
                        remainingBytes -= cached.bytes
                        result.coverage.readFiles += 1
                        content = cached.text
                    } else if let read = readLocalMarkdown(item.url, maxBytes: budget) {
                        remainingBytes -= read.bytes
                        result.coverage.readFiles += 1
                        content = read.text
                        cache?.store(
                            text: read.text,
                            bytes: read.bytes,
                            for: itemStdPath,
                            stamp: itemStamp
                        )
                    } else {
                        result.coverage.skippedFiles += 1
                    }
                }
            }
            var contentTransliterationMatch: Range<String.Index>?
            let contentMatch = content.map { body in
                let literalMatch = foldedTerms.indices.allSatisfy { index in
                    foldedPath.contains(foldedTerms[index]) || contains(body, terms[index])
                }
                guard !literalMatch else { return true }
                contentTransliterationMatch = transliteratedMatchRange(
                    in: body, query: queryTransliteration
                )
                return contentTransliterationMatch != nil
            } ?? false
            guard nameMatch || contentMatch else { continue }
            if !containmentValidated,
               LeafspanSearchFileAccess.fileStampIfContained(
                   item.url, inRootPath: rootPath, canonicalRootPath: canonicalRootPath
               ) == nil {
                continue
            }
            let exactNameMatch = entry.foldedName.contains(foldedQuery)
            let rawNameTerms = foldedTerms.allSatisfy { entry.foldedName.contains($0) }
            var nameFuzzyTokens: [[Character]]?
            let fuzzyNameTerms = terms.indices.allSatisfy { index in
                guard !entry.foldedName.contains(foldedTerms[index]) else { return true }
                guard let query = fuzzyQueryTerms[index] else { return false }
                if nameFuzzyTokens == nil {
                    nameFuzzyTokens = fuzzyTokens(in: item.name)
                }
                return fuzzyContains(nameFuzzyTokens ?? [], query: query)
            }
            let namePinyinMatch = canMatchPinyin
                && !exactNameMatch && !rawNameTerms && !rawPathTerms
                && matchesTransliteration(entry.nameTransliterationKey, query: queryTransliteration)
            let rank: Int
            if exactNameMatch { rank = 0 }
            else if rawNameTerms { rank = 1 }
            else if rawPathTerms { rank = 2 }
            else if namePinyinMatch { rank = 3 }
            else if pathPinyinMatch { rank = 4 }
            else if fuzzyNameTerms { rank = 5 }
            else if fuzzyPathTerms { rank = 6 }
            else { rank = 7 }
            let hit = LeafspanSearchHit(
                documentId: "workspace:" + item.url.path, chunkId: nil,
                title: item.name, uri: item.url.path, sourceType: "local",
                snippet: content.map { body in
                    if let contentTransliterationMatch {
                        return excerpt(body, matching: contentTransliterationMatch)
                    }
                    return excerpt(body, terms: terms)
                }, score: nil, headingPath: nil
            )
            ranked.append((hit, rank, order))
        }
        ranked.sort { $0.rank == $1.rank ? $0.order < $1.order : $0.rank < $1.rank }
        result.coverage.limited = result.coverage.limited || ranked.count > limits.results
        result.hits = ranked.prefix(limits.results).map(\.hit)
        return result
    }

    public static func merging(local: [LeafspanSearchHit], remote: [LeafspanSearchHit]) -> [LeafspanSearchHit] {
        let localPaths = Set(local.map(\.uri))
        let remoteByPath = Dictionary(grouping: remote.compactMap { hit -> LeafspanSearchHit? in
            guard let path = hit.localFileURL?.path, localPaths.contains(path) else { return nil }
            return hit
        }, by: { $0.localFileURL!.path })
        return local.flatMap { remoteByPath[$0.uri] ?? [$0] }
            + remote.filter { hit in
                guard let path = hit.localFileURL?.path else { return true }
                return !localPaths.contains(path)
            }
    }

    private static func transliterationToken(_ token: String) -> String? {
        LeafspanSearchIndex.transliterationToken(token)
    }

    /// A conservative ASCII-only prefilter. Removing separators can introduce
    /// false positives, but cannot hide a match produced by NaturalLanguage's
    /// word-token transliteration; possible matches still use the canonical path.
    public static func asciiTransliterationMayContain(_ text: String, query: String) -> Bool? {
        guard !query.isEmpty, query.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
        var normalized = [UInt8]()
        normalized.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            guard byte < 0x80 else { return nil }
            if byte >= 0x30 && byte <= 0x39 {
                normalized.append(byte)
            } else if byte >= 0x41 && byte <= 0x5A {
                normalized.append(byte + 0x20)
            } else if byte >= 0x61 && byte <= 0x7A {
                normalized.append(byte)
            }
        }
        return String(decoding: normalized, as: UTF8.self).contains(query)
    }

    /// Excerpt a literal or word-start pinyin body match using the same
    /// transliteration range as workspace search.
    public static func contentSnippet(
        _ content: String?, matching query: String, limit: Int = 120
    ) -> String? {
        let maximum = max(1, limit)
        guard let content, !content.isEmpty, !query.isEmpty, query.count <= maximum else { return nil }
        let match = content.range(
            of: query, options: [.caseInsensitive, .diacriticInsensitive]
        ) ?? transliteratedMatchRange(in: content, query: queryTransliterationKey(query))
        guard let match else { return nil }
        let matchLength = content.distance(from: match.lowerBound, to: match.upperBound)
        let context = max(8, (maximum - matchLength) / 2)
        let start = content.index(match.lowerBound, offsetBy: -context, limitedBy: content.startIndex)
            ?? content.startIndex
        let end = content.index(match.upperBound, offsetBy: context, limitedBy: content.endIndex)
            ?? content.endIndex
        let excerpt = content[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let clipped = String(excerpt.prefix(maximum))
        guard !clipped.isEmpty else { return nil }
        return (start > content.startIndex ? "…" : "") + clipped
            + (end < content.endIndex ? "…" : "")
    }

    /// Returns the source range for a word-start pinyin match in the original text.
    private static func transliteratedMatchRange(
        in text: String,
        query: LeafspanSearchTransliterationKey
    ) -> Range<String.Index>? {
        let needle = Array(query.value)
        guard needle.count >= 4 else { return nil }
        if asciiTransliterationMayContain(text, query: query.value) == false {
            return nil
        }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var key: [Character] = []
        var tokenStarts: [Int] = []
        var tokenEnds: [Int] = []
        var tokenRanges: [Range<String.Index>] = []

        for range in tokenizer.tokens(for: text.startIndex..<text.endIndex) {
            let token = String(text[range])
            guard let normalized = transliterationToken(token) else { continue }
            tokenStarts.append(key.count)
            key.append(contentsOf: normalized)
            tokenEnds.append(key.count)
            tokenRanges.append(range)
        }

        for index in tokenStarts.indices {
            let start = tokenStarts[index]
            let targetEnd = start + needle.count
            guard targetEnd <= key.count,
                  key[start..<targetEnd].elementsEqual(needle) else { continue }
            guard let endIndex = tokenEnds.firstIndex(where: { $0 >= targetEnd }) else {
                return nil
            }
            return tokenRanges[index].lowerBound..<tokenRanges[endIndex].upperBound
        }
        return nil
    }

    /// Match transliteration only at word starts. This prevents a query such as
    /// "shi jie" from matching the middle of the different words "历史结构".
    public static func transliteratedContains(_ text: String, _ query: String) -> Bool {
        transliteratedContains(text, queryKey: queryTransliterationKey(query))
    }

    public static func transliteratedContains(
        _ text: String,
        queryKey: LeafspanSearchTransliterationKey,
        useASCIIIndexFastPath: Bool = false
    ) -> Bool {
        guard queryKey.value.count >= 4 else { return false }
        return matchesTransliteration(
            transliterationKey(text, useASCIIIndexFastPath: useASCIIIndexFastPath),
            query: queryKey
        )
    }

    /// Query keys are short and reused across candidates. ASCII pinyin can use
    /// the parity-tested tokenizer instead of invoking NaturalLanguage per result.
    public static func queryTransliterationKey(_ value: String) -> LeafspanSearchTransliterationKey {
        transliterationKey(value, useASCIIIndexFastPath: true)
    }

    private static func matchesTransliteration(
        _ candidate: LeafspanSearchTransliterationKey,
        query: LeafspanSearchTransliterationKey,
        minimumTokenStart: Int = 0
    ) -> Bool {
        guard query.value.count >= 4 else { return false }
        return candidate.tokenStarts.contains { offset in
            guard offset >= minimumTokenStart else { return false }
            let start = candidate.value.index(candidate.value.startIndex, offsetBy: offset)
            return candidate.value[start...].hasPrefix(query.value)
        }
    }

    /// Conservative filename typo tolerance: one edit in a token of at least
    /// five characters. Exact substring matching remains the path for short terms.
    public static func fuzzyContains(_ text: String, _ query: String) -> Bool {
        guard let needle = fuzzyQueryCharacters(query) else { return false }
        let tokens = text.split { !$0.isLetter && !$0.isNumber }
        return tokens.contains { token in
            let candidate = Array(String(token).folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            ))
            return fuzzyContains(candidate, query: needle)
        }
    }

    private static func fuzzyQueryCharacters(_ query: String) -> [Character]? {
        let characters = Array(query.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        ))
        return characters.count >= 5 ? characters : nil
    }

    private static func fuzzyTokens(in text: String) -> [[Character]] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { token in
            Array(String(token).folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            ))
        }
    }

    private static func fuzzyContains(_ tokens: [[Character]], query: [Character]) -> Bool {
        tokens.contains { fuzzyContains($0, query: query) }
    }

    private static func fuzzyContains(_ candidate: [Character], query: [Character]) -> Bool {
        guard abs(candidate.count - query.count) <= 1 else { return false }
        var left = 0
        var right = 0
        var edits = 0
        while left < candidate.count, right < query.count {
            if candidate[left] == query[right] {
                left += 1
                right += 1
            } else {
                edits += 1
                if edits > 1 { return false }
                if candidate.count > query.count {
                    left += 1
                } else if candidate.count < query.count {
                    right += 1
                } else {
                    left += 1
                    right += 1
                }
            }
        }
        if left < candidate.count || right < query.count { edits += 1 }
        return edits <= 1
    }

    private static func transliterationKey(
        _ value: String, useASCIIIndexFastPath: Bool = false
    ) -> LeafspanSearchTransliterationKey {
        LeafspanSearchIndex.transliterationKey(value, useASCIIIndexFastPath: useASCIIIndexFastPath)
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func contains(_ text: String, _ query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    private static func excerpt(
        _ text: String,
        matching range: Range<String.Index>
    ) -> String {
        let start = text.index(range.lowerBound, offsetBy: -60, limitedBy: text.startIndex)
            ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 180, limitedBy: text.endIndex)
            ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + String(text[start..<end])
            + (end < text.endIndex ? "…" : "")
    }

    private static func excerpt(_ text: String, terms: [String]) -> String {
        let match = terms.compactMap {
            text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive])?.lowerBound
        }.min() ?? text.startIndex
        let start = text.index(match, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: 240, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + String(text[start..<end])
            + (end < text.endIndex ? "…" : "")
    }

    private static func readLeafnoteSearchableText(_ descriptorURL: URL, maxBytes: Int) -> (text: String, bytes: Int)? {
        guard maxBytes > 0 else { return nil }
        let descriptor = Darwin.open(descriptorURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_flags & UInt32(SF_DATALESS) == 0,
              info.st_size <= maxBytes,
              let data = try? file.read(upToCount: maxBytes + 1), data.count <= maxBytes,
              let decoded = try? JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data) else {
            return nil
        }
        return (decoded.searchableText, data.count)
    }

    private static func readLocalMarkdown(_ url: URL, maxBytes: Int) -> (text: String, bytes: Int)? {
        guard maxBytes > 0 else { return nil }
        let descriptor = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_flags & UInt32(SF_DATALESS) == 0,
              info.st_size <= maxBytes,
              let data = try? file.read(upToCount: maxBytes + 1), data.count <= maxBytes,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return (text, data.count)
    }
}
