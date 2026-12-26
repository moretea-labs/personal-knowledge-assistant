import Foundation
import NaturalLanguage

public struct LeafspanSearchHit: Decodable, Identifiable, Sendable, Equatable {
    public let documentId: String
    public let chunkId: String?
    public let title: String
    public let uri: String
    public let sourceType: String?
    public let snippet: String?
    public let score: Double?
    public let headingPath: String?

    public init(
        documentId: String,
        chunkId: String?,
        title: String,
        uri: String,
        sourceType: String?,
        snippet: String?,
        score: Double?,
        headingPath: String?
    ) {
        self.documentId = documentId
        self.chunkId = chunkId
        self.title = title
        self.uri = uri
        self.sourceType = sourceType
        self.snippet = snippet
        self.score = score
        self.headingPath = headingPath
    }

    public var id: String { chunkId ?? documentId }

    public var localFileURL: URL? {
        guard ["local", "local-pdf", "managed"].contains(sourceType?.lowercased() ?? ""),
              uri.hasPrefix("/"),
              !uri.hasPrefix("//"),
              !uri.contains("\0") else {
            return nil
        }
        return URL(fileURLWithPath: uri).standardizedFileURL
    }

    public var webURL: URL? {
        guard let url = URL(string: uri),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else {
            return nil
        }
        return url
    }

    public var sourceLabel: String {
        if let file = localFileURL {
            return file.path.contains("/Mobile Documents/") ? "iCloud Drive" : "Local file"
        }
        if webURL != nil { return "Web page" }
        return sourceType?.capitalized ?? "Source"
    }

    public var sourceLocation: String {
        if let file = localFileURL {
            return file.deletingLastPathComponent().lastPathComponent
        }
        if let url = webURL { return url.host ?? uri }
        return uri
    }
}

public struct LeafspanSearchTransliterationKey: Sendable, Equatable {
    public let value: String
    public let tokenStarts: Set<Int>

    public init(value: String, tokenStarts: Set<Int>) {
        self.value = value
        self.tokenStarts = tokenStarts
    }
}

public final class LeafspanSearchTransliterationTokenCache {
    private var values: [String: String] = [:]

    public init(reservingCapacity: Int = 0) {
        values.reserveCapacity(reservingCapacity)
    }

    public func resolve(_ token: String) -> String? {
        if let cached = values[token] { return cached }
        guard let normalized = LeafspanSearchIndex.transliterationToken(token) else {
            return nil
        }
        values[token] = normalized
        return normalized
    }
}

public struct LeafspanSearchDocument: Identifiable, Sendable, Equatable {
    public let url: URL
    public let name: String
    public let isMarkdown: Bool

    public init(url: URL, name: String, isMarkdown: Bool) {
        self.url = url.standardizedFileURL
        self.name = name
        self.isMarkdown = isMarkdown
    }

    public init(_ document: LeafspanDocument) {
        self.init(
            url: document.url,
            name: document.name,
            isMarkdown: document.kind == .markdown
        )
    }

    public var id: String { url.path }
}

public struct LeafspanSearchEntry: Identifiable, Sendable {
    public let item: LeafspanSearchDocument
    public let foldedName: String
    public let foldedFolder: String
    public let pathTransliterationKey: LeafspanSearchTransliterationKey
    public let nameTransliterationKey: LeafspanSearchTransliterationKey
    public let insertionOrder: Int

    public init(item: LeafspanSearchDocument, insertionOrder: Int) {
        let transliteration = LeafspanSearchIndex.transliterationKeys(
            path: item.url.path,
            filename: item.name,
            useASCIIIndexFastPath: true
        )
        self.init(
            item: item,
            foldedName: LeafspanSearchIndex.fold(item.name),
            foldedFolder: LeafspanSearchIndex.fold(item.url.deletingLastPathComponent().path),
            pathTransliterationKey: transliteration.path,
            nameTransliterationKey: transliteration.name,
            insertionOrder: insertionOrder
        )
    }

    public init(
        item: LeafspanSearchDocument,
        foldedName: String,
        foldedFolder: String,
        pathTransliterationKey: LeafspanSearchTransliterationKey,
        nameTransliterationKey: LeafspanSearchTransliterationKey,
        insertionOrder: Int
    ) {
        self.item = item
        self.foldedName = foldedName
        self.foldedFolder = foldedFolder
        self.pathTransliterationKey = pathTransliterationKey
        self.nameTransliterationKey = nameTransliterationKey
        self.insertionOrder = insertionOrder
    }

    public var id: String { item.id }

    public static func documents(from tree: [LeafspanDocument]) -> [LeafspanSearchDocument] {
        var result: [LeafspanSearchDocument] = []
        func visit(_ document: LeafspanDocument) {
            if document.kind == .folder {
                document.children.forEach(visit)
            } else {
                result.append(LeafspanSearchDocument(document))
            }
        }
        tree.forEach(visit)
        return result
    }

    public static func entries(from tree: [LeafspanDocument]) -> [LeafspanSearchEntry] {
        entries(from: tree, reusing: [])
    }

    public static func entries(
        from tree: [LeafspanDocument],
        reusing existing: [LeafspanSearchEntry]
    ) -> [LeafspanSearchEntry] {
        let documents = documents(from: tree)
        var existingByID: [String: LeafspanSearchEntry] = [:]
        existingByID.reserveCapacity(existing.count)
        for entry in existing {
            existingByID[entry.id] = entry
        }
        let cache = LeafspanSearchTransliterationTokenCache(
            reservingCapacity: max(64, documents.count * 2)
        )
        var entries = documents.enumerated().map { order, document in
            if let reused = existingByID[document.id], reused.item == document {
                return LeafspanSearchEntry(
                    item: document,
                    foldedName: reused.foldedName,
                    foldedFolder: reused.foldedFolder,
                    pathTransliterationKey: reused.pathTransliterationKey,
                    nameTransliterationKey: reused.nameTransliterationKey,
                    insertionOrder: order
                )
            }
            let keys = LeafspanSearchIndex.transliterationKeys(
                path: document.url.path,
                filename: document.name,
                useASCIIIndexFastPath: true,
                tokenCache: cache
            )
            return LeafspanSearchEntry(
                item: document,
                foldedName: LeafspanSearchIndex.fold(document.name),
                foldedFolder: LeafspanSearchIndex.fold(
                    document.url.deletingLastPathComponent().path
                ),
                pathTransliterationKey: keys.path,
                nameTransliterationKey: keys.name,
                insertionOrder: order
            )
        }
        entries.sort { lhs, rhs in
            let foldedComparison = lhs.foldedName.localizedStandardCompare(rhs.foldedName)
            if foldedComparison != .orderedSame {
                return foldedComparison == .orderedAscending
            }
            let nameComparison = lhs.item.name.localizedStandardCompare(rhs.item.name)
            if nameComparison != .orderedSame {
                return nameComparison == .orderedAscending
            }
            return lhs.insertionOrder < rhs.insertionOrder
        }
        return entries
    }
}

public enum LeafspanSearchIndex {
    public static func fold(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .current
        )
    }

    public static func transliterationToken(_ token: String) -> String? {
        let latin = token.applyingTransform(.toLatin, reverse: false) ?? token
        let folded = latin.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
        let normalized = String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        })
        return normalized.isEmpty ? nil : normalized
    }

    private static func normalizedToken(
        _ token: String,
        cache: LeafspanSearchTransliterationTokenCache?
    ) -> String? {
        cache?.resolve(token) ?? transliterationToken(token)
    }

    public static func transliterationKey(
        _ value: String,
        useASCIIIndexFastPath: Bool = false,
        tokenCache: LeafspanSearchTransliterationTokenCache? = nil
    ) -> LeafspanSearchTransliterationKey {
        if useASCIIIndexFastPath {
            let folded = value.folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            )
            if folded.utf8.allSatisfy({ $0 < 0x80 }) {
                var keyBytes = [UInt8]()
                var tokenStarts = Set<Int>()
                var insideToken = false
                for byte in folded.utf8 {
                    let isAlphanumeric =
                        (byte >= 0x30 && byte <= 0x39)
                        || (byte >= 0x41 && byte <= 0x5A)
                        || (byte >= 0x61 && byte <= 0x7A)
                    if isAlphanumeric {
                        if !insideToken { tokenStarts.insert(keyBytes.count) }
                        keyBytes.append(byte)
                        insideToken = true
                    } else if byte == 0x27 && insideToken {
                        continue
                    } else {
                        insideToken = false
                    }
                }
                return LeafspanSearchTransliterationKey(
                    value: String(decoding: keyBytes, as: UTF8.self),
                    tokenStarts: tokenStarts
                )
            }
        }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = value
        var key = ""
        var tokenStarts = Set<Int>()
        for range in tokenizer.tokens(for: value.startIndex..<value.endIndex) {
            let token = String(value[range])
            guard let normalized = normalizedToken(token, cache: tokenCache) else {
                continue
            }
            tokenStarts.insert(key.count)
            key.append(normalized)
        }
        return LeafspanSearchTransliterationKey(value: key, tokenStarts: tokenStarts)
    }

    public static func transliterationKeys(
        path: String,
        filename: String,
        useASCIIIndexFastPath: Bool = false,
        tokenCache: LeafspanSearchTransliterationTokenCache? = nil
    ) -> (
        path: LeafspanSearchTransliterationKey,
        name: LeafspanSearchTransliterationKey
    ) {
        guard path.hasSuffix(filename),
              let filenameStart = path.index(
                path.endIndex,
                offsetBy: -filename.count,
                limitedBy: path.startIndex
              ) else {
            return (
                transliterationKey(
                    path,
                    useASCIIIndexFastPath: useASCIIIndexFastPath,
                    tokenCache: tokenCache
                ),
                transliterationKey(
                    filename,
                    useASCIIIndexFastPath: useASCIIIndexFastPath,
                    tokenCache: tokenCache
                )
            )
        }

        if useASCIIIndexFastPath,
           path.utf8.allSatisfy({ $0 < 0x80 })
            || path.folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            ).utf8.allSatisfy({ $0 < 0x80 }) {
            return (
                transliterationKey(
                    path,
                    useASCIIIndexFastPath: true,
                    tokenCache: tokenCache
                ),
                transliterationKey(
                    filename,
                    useASCIIIndexFastPath: true,
                    tokenCache: tokenCache
                )
            )
        }

        let filenameIsASCII = useASCIIIndexFastPath
            && (filename.utf8.allSatisfy({ $0 < 0x80 })
                || filename.folding(
                    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                    locale: .current
                ).utf8.allSatisfy({ $0 < 0x80 }))

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = path
        var pathValue = ""
        var pathStarts = Set<Int>()
        var nameValue = ""
        var nameStarts = Set<Int>()

        for range in tokenizer.tokens(for: path.startIndex..<path.endIndex) {
            guard let normalized = normalizedToken(
                String(path[range]),
                cache: tokenCache
            ) else {
                continue
            }
            pathStarts.insert(pathValue.count)
            pathValue.append(normalized)
            if !filenameIsASCII, range.lowerBound >= filenameStart {
                nameStarts.insert(nameValue.count)
                nameValue.append(normalized)
            }
        }

        let pathKey = LeafspanSearchTransliterationKey(
            value: pathValue,
            tokenStarts: pathStarts
        )
        let nameKey = filenameIsASCII
            ? transliterationKey(
                filename,
                useASCIIIndexFastPath: true,
                tokenCache: tokenCache
            )
            : LeafspanSearchTransliterationKey(
                value: nameValue,
                tokenStarts: nameStarts
            )
        return (pathKey, nameKey)
    }
}
