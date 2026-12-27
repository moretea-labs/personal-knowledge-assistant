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

    private static let leafnoteDescriptorFilenames = ["manifest.json", "document.json"]

    public func invalidate(path: String) {
        let stdURL = URL(fileURLWithPath: path).standardizedFileURL
        let stdPath = stdURL.path
        let canonicalPath = stdURL.resolvingSymlinksInPath().standardizedFileURL.path
        lock.lock()
        for candidate in Set([stdPath, canonicalPath]) {
            if let removed = entries.removeValue(forKey: candidate) {
                currentTotalBytes = max(0, currentTotalBytes - removed.bytes)
            }
            for filename in Self.leafnoteDescriptorFilenames {
                let leafnoteDescriptor = candidate == "/" ? "/\(filename)" : "\(candidate)/\(filename)"
                if let removed = entries.removeValue(forKey: leafnoteDescriptor) {
                    currentTotalBytes = max(0, currentTotalBytes - removed.bytes)
                }
            }
        }
        lock.unlock()
    }

    public func invalidateSubtree(path: String) {
        let stdURL = URL(fileURLWithPath: path).standardizedFileURL
        let stdPath = stdURL.path
        let canonicalPath = stdURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidates = Set([stdPath, canonicalPath])
        let prefixes = candidates.map { $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/") }
        lock.lock()
        let matchingKeys = entries.keys.filter { key in
            candidates.contains(key) || prefixes.contains(where: { key.hasPrefix($0) })
        }
        for key in matchingKeys {
            if let removed = entries.removeValue(forKey: key) {
                currentTotalBytes = max(0, currentTotalBytes - removed.bytes)
            }
        }
        lock.unlock()
    }

    @discardableResult
    public func prune(underRoot rootPath: String, keepingPaths validPaths: Set<String>) -> Int {
        let rootURL = URL(fileURLWithPath: rootPath).standardizedFileURL
        let standardizedRoot = rootURL.path
        let canonicalRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let prefixes = Set([standardizedRoot, canonicalRoot]).map {
            $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/")
        }
        var expandedValidPaths = validPaths
        for path in validPaths {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            expandedValidPaths.insert(url.path)
            expandedValidPaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
        }
        lock.lock()
        defer { lock.unlock() }
        var removedCount = 0
        for key in Array(entries.keys) where prefixes.contains(where: { key.hasPrefix($0) }) {
            let isLeafnoteDescriptorAlive = Self.leafnoteDescriptorFilenames.contains { filename in
                let suffix = "/\(filename)"
                return key.hasSuffix(suffix)
                    && expandedValidPaths.contains(String(key.dropLast(suffix.count)))
            }
            let isDocumentAlive = expandedValidPaths.contains(key) || isLeafnoteDescriptorAlive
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

    private struct PreparedSearchQuery {
        let terms: [String]
        let rootPath: String
        let canonicalRootPath: String
        let rootPathPrefix: String
        let rootPathPrefixLength: Int
        let canonicalRootPathPrefix: String
        let canonicalRootPathPrefixLength: Int
        let foldedRootPath: String
        let foldedFolderPrefix: String
        let foldedCanonicalRootPath: String
        let foldedCanonicalFolderPrefix: String
        let foldedQuery: String
        let foldedTerms: [String]
        let fuzzyQueryTerms: [[Character]?]
        let queryTransliteration: LeafspanSearchTransliterationKey
        let canMatchPinyin: Bool
        let queryContainsHan: Bool
        let rootTransliterationLength: Int
        let canonicalRootTransliterationLength: Int
    }

    private struct BodyReadState {
        var remainingBytes: Int
        var attemptedFiles: Int = 0
        var coverage: Coverage = Coverage()
    }

    public static func search(
        entries: [LeafspanSearchEntry], root: URL, query: String,
        draftURL: URL? = nil, draft: String? = nil,
        searchBodies: Bool = true, limits: Limits = Limits(),
        cache: LeafspanWorkspaceSearchCache? = nil
    ) -> Result {
        guard limits.results > 0, let prepared = prepareQuery(query, root: root) else {
            return Result()
        }
        var state = BodyReadState(remainingBytes: max(0, limits.totalBytes))
        var ranked: [(item: LeafspanSearchDocument, content: String?, transliterationMatch: Range<String.Index>?, rank: Int, order: Int)] = []

        for (order, entry) in entries.enumerated() {
            if Task.isCancelled { break }
            if let matched = evaluateEntry(
                entry,
                order: order,
                prepared: prepared,
                draftURL: draftURL,
                draft: draft,
                searchBodies: searchBodies,
                limits: limits,
                cache: cache,
                state: &state
            ) {
                ranked.append(matched)
            }
        }
        ranked.sort { $0.rank == $1.rank ? $0.order < $1.order : $0.rank < $1.rank }
        state.coverage.limited = state.coverage.limited || ranked.count > limits.results
        let hits = ranked.prefix(limits.results).map { match in
            buildSearchHit(
                item: match.item,
                content: match.content,
                transliterationMatch: match.transliterationMatch,
                terms: prepared.terms
            )
        }
        return Result(
            hits: hits,
            coverage: state.coverage
        )
    }

    private static func prepareQuery(_ query: String, root: URL) -> PreparedSearchQuery? {
        let rawTerms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var terms: [String] = []
        var seenFoldedTerms: Set<String> = []
        for rawTerm in rawTerms {
            let expanded: [String]
            if LeafspanChineseTokenizer.containsHan(rawTerm) {
                let segmented = LeafspanChineseTokenizer.tokenize(
                    rawTerm,
                    includeBigramsForCompoundHan: false,
                    includeStopWords: true,
                    includeSingleCharacterNonHan: true
                )
                expanded = segmented.isEmpty ? [rawTerm] : segmented
            } else {
                expanded = [rawTerm]
            }
            for term in expanded {
                let folded = fold(term)
                if seenFoldedTerms.insert(folded).inserted {
                    terms.append(term)
                }
            }
        }
        guard !terms.isEmpty else { return nil }
        let rootPath = root.standardizedFileURL.path
        let canonicalRootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let rootPathPrefix = rootPath == "/" ? "/" : (rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
        let canonicalRootPathPrefix = canonicalRootPath == "/" ? "/" : (canonicalRootPath.hasSuffix("/") ? canonicalRootPath : canonicalRootPath + "/")
        let foldedRootPath = fold(rootPath)
        let foldedFolderPrefix = foldedRootPath.hasSuffix("/") ? foldedRootPath : foldedRootPath + "/"
        let foldedCanonicalRootPath = canonicalRootPath == rootPath ? foldedRootPath : fold(canonicalRootPath)
        let foldedCanonicalFolderPrefix = foldedCanonicalRootPath.hasSuffix("/") ? foldedCanonicalRootPath : foldedCanonicalRootPath + "/"
        // Normalize the query once. NaturalLanguage tokenization and pinyin
        // transforms are substantially more expensive than literal path checks.
        let queryContainsHan = LeafspanChineseTokenizer.containsHan(query)
        let queryTransliteration = queryTransliterationKey(query)
        let canMatchPinyin = queryTransliteration.value.count >= 4
        let rootTransliterationLength = canMatchPinyin
            ? queryTransliterationKey(rootPath).value.count
            : 0
        let canonicalRootTransliterationLength: Int
        if canMatchPinyin && canonicalRootPath != rootPath {
            canonicalRootTransliterationLength = queryTransliterationKey(canonicalRootPath).value.count
        } else {
            canonicalRootTransliterationLength = rootTransliterationLength
        }
        return PreparedSearchQuery(
            terms: terms,
            rootPath: rootPath,
            canonicalRootPath: canonicalRootPath,
            rootPathPrefix: rootPathPrefix,
            rootPathPrefixLength: rootPathPrefix.count,
            canonicalRootPathPrefix: canonicalRootPathPrefix,
            canonicalRootPathPrefixLength: canonicalRootPathPrefix.count,
            foldedRootPath: foldedRootPath,
            foldedFolderPrefix: foldedFolderPrefix,
            foldedCanonicalRootPath: foldedCanonicalRootPath,
            foldedCanonicalFolderPrefix: foldedCanonicalFolderPrefix,
            foldedQuery: fold(query),
            foldedTerms: terms.map(fold),
            fuzzyQueryTerms: terms.map(fuzzyQueryCharacters),
            queryTransliteration: queryTransliteration,
            canMatchPinyin: canMatchPinyin,
            queryContainsHan: queryContainsHan,
            rootTransliterationLength: rootTransliterationLength,
            canonicalRootTransliterationLength: canonicalRootTransliterationLength
        )
    }

    private static func evaluateEntry(
        _ entry: LeafspanSearchEntry,
        order: Int,
        prepared: PreparedSearchQuery,
        draftURL: URL?,
        draft: String?,
        searchBodies: Bool,
        limits: Limits,
        cache: LeafspanWorkspaceSearchCache?,
        state: inout BodyReadState
    ) -> (item: LeafspanSearchDocument, content: String?, transliterationMatch: Range<String.Index>?, rank: Int, order: Int)? {
        let item = entry.item
        let matchedPrefixLength: Int
        let matchedRootTransliterationLength: Int
        let useCanonicalRoot: Bool
        if item.id.hasPrefix(prepared.rootPathPrefix) {
            matchedPrefixLength = prepared.rootPathPrefixLength
            matchedRootTransliterationLength = prepared.rootTransliterationLength
            useCanonicalRoot = false
        } else if prepared.canonicalRootPathPrefix != prepared.rootPathPrefix,
                  item.id.hasPrefix(prepared.canonicalRootPathPrefix) {
            matchedPrefixLength = prepared.canonicalRootPathPrefixLength
            matchedRootTransliterationLength = prepared.canonicalRootTransliterationLength
            useCanonicalRoot = true
        } else {
            return nil
        }
        let path = String(item.id.dropFirst(matchedPrefixLength))
        let foldedPath = foldedRelativePath(
            for: entry,
            path: path,
            prepared: prepared,
            useCanonicalRoot: useCanonicalRoot
        )
        let rawPathTerms = prepared.foldedTerms.allSatisfy { foldedPath.contains($0) }
        let fuzzyPathTerms = matchesFuzzyTerms(in: foldedPath, rawText: path, prepared: prepared)
        let pathPinyinMatch = !rawPathTerms
            && isPinyinEligible(candidate: path, prepared: prepared)
            && matchesTransliteration(
                entry.pathTransliterationKey,
                query: prepared.queryTransliteration,
                minimumTokenStart: matchedRootTransliterationLength
            )
        let namePinyinMatch = !rawPathTerms
            && isPinyinEligible(candidate: entry.item.name, prepared: prepared)
            && matchesTransliteration(
                entry.nameTransliterationKey,
                query: prepared.queryTransliteration
            )
        let nameMatch = fuzzyPathTerms || pathPinyinMatch || namePinyinMatch
        var content: String?
        var containmentValidated = false
        let isLeafnote = item.url.pathExtension.lowercased() == "leafnote"
        if searchBodies, !nameMatch, (item.isMarkdown || isLeafnote) {
            guard let itemStamp = LeafspanSearchFileAccess.fileStampIfContained(
                item.url, inRootPath: prepared.rootPath, canonicalRootPath: prepared.canonicalRootPath
            ) else { return nil }
            containmentValidated = true
            content = loadSearchableBody(
                for: item,
                isLeafnote: isLeafnote,
                itemStamp: itemStamp,
                draftURL: draftURL,
                draft: draft,
                limits: limits,
                cache: cache,
                prepared: prepared,
                state: &state
            )
        }
        let bodyMatch = matchBodyContent(content, foldedPath: foldedPath, prepared: prepared)
        guard nameMatch || bodyMatch.matched else { return nil }
        if !containmentValidated,
           LeafspanSearchFileAccess.fileStampIfContained(
               item.url, inRootPath: prepared.rootPath, canonicalRootPath: prepared.canonicalRootPath
           ) == nil {
            return nil
        }
        let rank = rankForMatch(
            entry: entry,
            rawPathTerms: rawPathTerms,
            fuzzyPathTerms: fuzzyPathTerms,
            namePinyinMatch: namePinyinMatch,
            pathPinyinMatch: pathPinyinMatch,
            prepared: prepared
        )
        return (item, content, bodyMatch.transliterationMatch, rank, order)
    }

    private static func foldedRelativePath(
        for entry: LeafspanSearchEntry,
        path: String,
        prepared: PreparedSearchQuery,
        useCanonicalRoot: Bool
    ) -> String {
        // Quick Open already owns normalized folder/name keys for this exact
        // workspace snapshot. Reuse them rather than case/diacritic-folding
        // every path and filename again on each search keystroke.
        let targetRoot = useCanonicalRoot ? prepared.foldedCanonicalRootPath : prepared.foldedRootPath
        let targetPrefix = useCanonicalRoot ? prepared.foldedCanonicalFolderPrefix : prepared.foldedFolderPrefix
        if entry.foldedFolder == targetRoot {
            return entry.foldedName
        }
        if entry.foldedFolder.hasPrefix(targetPrefix) {
            let relativeFolder = entry.foldedFolder.dropFirst(targetPrefix.count)
            return relativeFolder.isEmpty
                ? entry.foldedName
                : String(relativeFolder) + "/" + entry.foldedName
        }
        return fold(path)
    }

    private static func matchesFuzzyTerms(
        in foldedText: String,
        rawText: String,
        prepared: PreparedSearchQuery
    ) -> Bool {
        var cachedTokens: [[Character]]?
        return prepared.terms.indices.allSatisfy { index in
            guard !foldedText.contains(prepared.foldedTerms[index]) else { return true }
            guard let query = prepared.fuzzyQueryTerms[index] else { return false }
            if cachedTokens == nil {
                cachedTokens = fuzzyTokens(in: rawText)
            }
            return fuzzyContains(cachedTokens ?? [], query: query)
        }
    }

    private static func loadSearchableBody(
        for item: LeafspanSearchDocument,
        isLeafnote: Bool,
        itemStamp: LeafspanSearchFileStamp,
        draftURL: URL?,
        draft: String?,
        limits: Limits,
        cache: LeafspanWorkspaceSearchCache?,
        prepared: PreparedSearchQuery,
        state: inout BodyReadState
    ) -> String? {
        if item.isMarkdown, let draft, isMatchingDraftURL(item.url, draftURL: draftURL) {
            return draft
        }
        if isLeafnote {
            if state.attemptedFiles >= limits.files || state.remainingBytes <= 0 {
                state.coverage.limited = true
                state.coverage.skippedFiles += 1
                return nil
            }
            guard let descriptorURL = resolveLeafnoteDescriptorURL(for: item.url),
                  let descriptorStamp = LeafspanSearchFileAccess.fileStampIfContained(
                    descriptorURL, inRootPath: prepared.rootPath, canonicalRootPath: prepared.canonicalRootPath
                  ),
                  !descriptorStamp.isDataless else {
                state.coverage.skippedFiles += 1
                return nil
            }
            return readCachedOrLocalFile(
                url: descriptorURL,
                stamp: descriptorStamp,
                limits: limits,
                cache: cache,
                state: &state,
                reader: readLeafnoteSearchableText
            )
        }
        if itemStamp.isDataless {
            state.coverage.skippedFiles += 1
            return nil
        }
        if state.attemptedFiles >= limits.files || state.remainingBytes <= 0 {
            state.coverage.limited = true
            state.coverage.skippedFiles += 1
            return nil
        }
        return readCachedOrLocalFile(
            url: item.url,
            stamp: itemStamp,
            limits: limits,
            cache: cache,
            state: &state,
            reader: readLocalMarkdown
        )
    }

    private static func readCachedOrLocalFile(
        url: URL,
        stamp: LeafspanSearchFileStamp,
        limits: Limits,
        cache: LeafspanWorkspaceSearchCache?,
        state: inout BodyReadState,
        reader: (URL, Int) -> (text: String, bytes: Int)?
    ) -> String? {
        state.attemptedFiles += 1
        let budget = min(max(0, limits.bytesPerFile), state.remainingBytes)
        let stdPath = url.standardizedFileURL.path
        if let cached = cache?.cachedText(for: stdPath, matching: stamp),
           cached.bytes <= budget {
            state.remainingBytes -= cached.bytes
            state.coverage.readFiles += 1
            return cached.text
        }
        if let read = reader(url, budget) {
            state.remainingBytes -= read.bytes
            state.coverage.readFiles += 1
            cache?.store(text: read.text, bytes: read.bytes, for: stdPath, stamp: stamp)
            return read.text
        }
        state.coverage.skippedFiles += 1
        return nil
    }

    private static func matchBodyContent(
        _ content: String?,
        foldedPath: String,
        prepared: PreparedSearchQuery
    ) -> (matched: Bool, transliterationMatch: Range<String.Index>?) {
        guard let body = content else { return (false, nil) }
        let literalMatch = prepared.foldedTerms.indices.allSatisfy { index in
            foldedPath.contains(prepared.foldedTerms[index]) || contains(body, prepared.terms[index])
        }
        if literalMatch { return (true, nil) }
        guard prepared.canMatchPinyin, !prepared.queryContainsHan else { return (false, nil) }
        let transliterationMatch = transliteratedMatchRange(
            in: body, query: prepared.queryTransliteration
        )
        return (transliterationMatch != nil, transliterationMatch)
    }

    private static func isPinyinEligible(
        candidate: String,
        prepared: PreparedSearchQuery
    ) -> Bool {
        guard prepared.canMatchPinyin else { return false }
        guard prepared.queryContainsHan else { return true }
        if candidate.utf8.allSatisfy({ $0 < 0x80 }) { return true }
        return !LeafspanChineseTokenizer.containsHan(candidate)
    }

    private static func rankForMatch(
        entry: LeafspanSearchEntry,
        rawPathTerms: Bool,
        fuzzyPathTerms: Bool,
        namePinyinMatch: Bool,
        pathPinyinMatch: Bool,
        prepared: PreparedSearchQuery
    ) -> Int {
        let exactNameMatch = entry.foldedName.contains(prepared.foldedQuery)
        let rawNameTerms = prepared.foldedTerms.allSatisfy { entry.foldedName.contains($0) }
        let fuzzyNameTerms = matchesFuzzyTerms(
            in: entry.foldedName, rawText: entry.item.name, prepared: prepared
        )
        let effectiveNamePinyinMatch = namePinyinMatch && !exactNameMatch && !rawNameTerms && !rawPathTerms
        if exactNameMatch { return 0 }
        if rawNameTerms { return 1 }
        if rawPathTerms { return 2 }
        if effectiveNamePinyinMatch { return 3 }
        if pathPinyinMatch { return 4 }
        if fuzzyNameTerms { return 5 }
        if fuzzyPathTerms { return 6 }
        return 7
    }

    private static func buildSearchHit(
        item: LeafspanSearchDocument,
        content: String?,
        transliterationMatch: Range<String.Index>?,
        terms: [String]
    ) -> LeafspanSearchHit {
        LeafspanSearchHit(
            documentId: "workspace:" + item.url.path, chunkId: nil,
            title: item.name, uri: item.url.path, sourceType: "local",
            snippet: content.map { body in
                if let transliterationMatch {
                    return excerpt(body, matching: transliterationMatch)
                }
                return excerpt(body, terms: terms)
            }, score: nil, headingPath: nil
        )
    }

    public static func merging(local: [LeafspanSearchHit], remote: [LeafspanSearchHit]) -> [LeafspanSearchHit] {
        let localKeys = Set(local.map { canonicalLocalKey(forPath: $0.uri) })
        let remoteByKey = Dictionary(grouping: remote.compactMap { hit -> LeafspanSearchHit? in
            guard let path = hit.localFileURL?.path else { return nil }
            let key = canonicalLocalKey(forPath: path)
            return localKeys.contains(key) ? hit : nil
        }, by: { canonicalLocalKey(forPath: $0.localFileURL!.path) })
        return local.flatMap { remoteByKey[canonicalLocalKey(forPath: $0.uri)] ?? [$0] }
            + remote.filter { hit in
                guard let path = hit.localFileURL?.path else { return true }
                return !localKeys.contains(canonicalLocalKey(forPath: path))
            }
    }

    private static func canonicalLocalKey(forPath path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func isMatchingDraftURL(_ itemURL: URL, draftURL: URL?) -> Bool {
        guard let draftURL else { return false }
        let stdItem = itemURL.standardizedFileURL
        let stdDraft = draftURL.standardizedFileURL
        if stdItem == stdDraft { return true }
        return stdItem.resolvingSymlinksInPath().standardizedFileURL
            == stdDraft.resolvingSymlinksInPath().standardizedFileURL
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
        let leading = min(22, max(8, (maximum - matchLength) / 3))
        let trailing = max(leading, maximum - matchLength - leading)
        let start = content.index(match.lowerBound, offsetBy: -leading, limitedBy: content.startIndex)
            ?? content.startIndex
        let end = content.index(match.upperBound, offsetBy: trailing, limitedBy: content.endIndex)
            ?? content.endIndex
        let rawExcerpt = content[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let cleaned = sanitizeSnippetMarkdown(rawExcerpt)
        let clipped = String(cleaned.prefix(maximum))
        guard !clipped.isEmpty else { return nil }
        return (start > content.startIndex ? "…" : "") + clipped
            + (end < content.endIndex ? "…" : "")
    }

    private static let wikiLinkSnippetRegex = try? NSRegularExpression(pattern: #"\[\[([^\]]+)\]\]"#)
    private static let markdownLinkSnippetRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]*\)"#)
    private static let truncatedMarkdownLinkSnippetRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]*$"#)
    private static let headingPrefixSnippetRegex = try? NSRegularExpression(pattern: #"(^|\s)#{1,6}\s+"#)

    private static func extractWikiLinkLabel(from inner: String) -> String {
        if let pipe = inner.firstIndex(of: "|") {
            return String(inner[inner.index(after: pipe)...])
        }
        return inner.split(separator: "/").last.map(String.init) ?? inner
    }

    public static func sanitizeSnippetMarkdown(_ excerpt: String) -> String {
        var text = excerpt
        if let regex = wikiLinkSnippetRegex {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range).reversed() {
                guard let fullRange = Range(match.range, in: text),
                      let innerRange = Range(match.range(at: 1), in: text) else { continue }
                text.replaceSubrange(fullRange, with: extractWikiLinkLabel(from: String(text[innerRange])))
            }
        }
        // Collapse an unclosed trailing wikilink fragment left when a snippet is truncated mid-link.
        if let openRange = text.range(of: "[[", options: .backwards),
           text[openRange.upperBound...].contains("]]") == false {
            let label = extractWikiLinkLabel(from: String(text[openRange.upperBound...]))
            text.replaceSubrange(openRange.lowerBound..<text.endIndex, with: label)
        }
        if let regex = markdownLinkSnippetRegex {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        if let regex = truncatedMarkdownLinkSnippetRegex {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        if let regex = headingPrefixSnippetRegex {
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        for token in ["**", "__", "`"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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
        if text.contains(query) { return true }
        return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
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
        var start = text.index(match, offsetBy: -60, limitedBy: text.startIndex) ?? text.startIndex
        // Keep `[Page N]` snippets anchored to the page containing `match` so a
        // preceding page's `[Page N-1]` marker never hijacks page-number extraction.
        if let pageMarker = text.range(of: "[Page ", options: .backwards, range: text.startIndex..<match),
           pageMarker.lowerBound >= start || text[start..<match].contains("[Page ") {
            start = pageMarker.lowerBound
        } else if let lineStart = text.range(of: "\n", options: .backwards, range: start..<match),
                  let pageMarker = text.range(of: "[Page ", options: .backwards, range: text.startIndex..<match),
                  pageMarker.lowerBound >= lineStart.upperBound {
            start = pageMarker.lowerBound
        } else if let prevPage = text.range(of: "[Page ", options: .backwards, range: text.startIndex..<match),
                  prevPage.lowerBound < start,
                  let matchPrefixRange = text.range(of: "\n", options: .backwards, range: text.startIndex..<match),
                  prevPage.lowerBound >= matchPrefixRange.upperBound {
            start = prevPage.lowerBound
        }
        let end = text.index(start, offsetBy: 240, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + String(text[start..<end])
            + (end < text.endIndex ? "…" : "")
    }

    private static func resolveLeafnoteDescriptorURL(for packageURL: URL) -> URL? {
        LeafspanSearchFileAccess.resolveLeafnoteDescriptorURL(for: packageURL)
    }

    private static func readLeafnoteSearchableText(_ descriptorURL: URL, maxBytes: Int) -> (text: String, bytes: Int)? {
        guard let result = LeafspanSearchFileAccess.readLeafnoteDescriptor(descriptorURL, maxBytes: maxBytes) else {
            return nil
        }
        return (result.descriptor.pageAwareSearchableText, result.bytes)
    }

    private static func readLocalMarkdown(_ url: URL, maxBytes: Int) -> (text: String, bytes: Int)? {
        LeafspanSearchFileAccess.readLocalMarkdown(url, maxBytes: maxBytes)
    }
}
