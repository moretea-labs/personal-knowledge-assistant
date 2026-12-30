import CoreSpotlight
import Foundation
import LeafspanShared
import UniformTypeIdentifiers

protocol IPadSpotlightIndexClient: AnyObject {
    func indexSearchableItems(_ items: [CSSearchableItem]) async throws
    func deleteSearchableItems(withIdentifiers identifiers: [String]) async throws
    func deleteSearchableItems(withDomainIdentifiers domainIdentifiers: [String]) async throws
}

final class SystemSpotlightIndexClient: IPadSpotlightIndexClient {
    private let index: CSSearchableIndex

    init(index: CSSearchableIndex = .default()) {
        self.index = index
    }

    func indexSearchableItems(_ items: [CSSearchableItem]) async throws {
        guard !items.isEmpty else { return }
        try await index.indexSearchableItems(items)
    }

    func deleteSearchableItems(withIdentifiers identifiers: [String]) async throws {
        guard !identifiers.isEmpty else { return }
        try await index.deleteSearchableItems(withIdentifiers: identifiers)
    }

    func deleteSearchableItems(withDomainIdentifiers domainIdentifiers: [String]) async throws {
        guard !domainIdentifiers.isEmpty else { return }
        try await index.deleteSearchableItems(withDomainIdentifiers: domainIdentifiers)
    }
}

struct IPadSpotlightItemSignature: Equatable, Sendable {
    let modifiedAt: Date?
    let name: String
    let kind: LeafspanDocumentKind
    let contentRevision: UInt64
}

enum IPadSpotlightIdentifierCodec {
    static let domainIdentifier = "com.leafspan.ipad.notes"
    static let identifierPrefix = "leafspan-doc:"

    static func identifier(for url: URL) -> String {
        identifierPrefix + url.standardizedFileURL.path
    }

    static func fileURL(from identifier: String) -> URL? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        let path = String(identifier.dropFirst(identifierPrefix.count))
        guard !path.isEmpty, path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    static func documentURL(from userActivity: NSUserActivity) -> URL? {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String
        else {
            return nil
        }
        return fileURL(from: identifier)
    }
}

enum IPadSpotlightItemBuilder {
    static let maxSnippetLength = 240
    static let maxTextContentLength = 4096

    static func isSymbolicLink(at url: URL, fileManager: FileManager = .default) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }

    static func buildItem(
        for document: LeafspanDocument,
        workspaceRoot: URL?,
        snippetProvider: (@Sendable (URL) -> String?)? = defaultSnippet
    ) -> CSSearchableItem? {
        guard document.kind.opensInsideLeafspan,
              !isSymbolicLink(at: document.url) else { return nil }

        let identifier = IPadSpotlightIdentifierCodec.identifier(for: document.url)
        let contentType = utType(for: document.kind)
        let attributes = CSSearchableItemAttributeSet(contentType: contentType)

        let displayTitle = document.url.deletingPathExtension().lastPathComponent
        attributes.title = displayTitle.isEmpty ? document.name : displayTitle
        attributes.displayName = attributes.title
        attributes.contentModificationDate = document.modifiedAt
        attributes.lastUsedDate = document.modifiedAt

        let relativeFolder = relativeFolderPath(for: document.url, workspaceRoot: workspaceRoot)
        let kindLabel = localizedKindLabel(for: document.kind)

        var descriptionParts: [String] = [kindLabel]
        if let relativeFolder, !relativeFolder.isEmpty {
            descriptionParts.append(relativeFolder)
        }
        if (document.kind == .markdown || document.kind == .handwritten),
           let fullSnippet = snippetProvider?(document.url),
           !fullSnippet.isEmpty {
            let preview = clippedText(fullSnippet, maxLength: maxSnippetLength)
            if !preview.isEmpty {
                descriptionParts.append(preview)
            }
            attributes.textContent = clippedText(fullSnippet, maxLength: maxTextContentLength)
        }
        attributes.contentDescription = descriptionParts.joined(separator: " · ")

        var keywords: [String] = [displayTitle, document.name, kindLabel]
        if let relativeFolder, !relativeFolder.isEmpty {
            keywords.append(contentsOf: relativeFolder.split(separator: "/").map(String.init))
        }
        let ext = document.url.pathExtension.lowercased()
        if !ext.isEmpty {
            keywords.append(ext)
        }
        attributes.keywords = Array(Set(keywords.filter { !$0.isEmpty }))

        return CSSearchableItem(
            uniqueIdentifier: identifier,
            domainIdentifier: IPadSpotlightIdentifierCodec.domainIdentifier,
            attributeSet: attributes
        )
    }

    static func defaultSnippet(for url: URL) -> String? {
        if url.pathExtension.lowercased() == "leafnote" {
            return defaultHandwrittenText(at: url)
        }
        return defaultMarkdownSnippet(at: url)
    }

    static func defaultHandwrittenText(at url: URL) -> String? {
        guard !isSymbolicLink(at: url),
              let raw = LeafspanHandwrittenSearchReader.searchableText(atPackageURL: url) else {
            return nil
        }
        return clippedText(raw, maxLength: maxTextContentLength)
    }

    static func clippedText(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxLength > 0 else { return "" }
        if trimmed.count <= maxLength {
            return trimmed
        }
        let endIdx = trimmed.index(trimmed.startIndex, offsetBy: maxLength)
        return String(trimmed[..<endIdx]).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func defaultMarkdownSnippet(at url: URL) -> String? {
        guard !isSymbolicLink(at: url),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url),
              !LeafspanCloudFileInspector.isDataless(url) else {
            return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096),
              let raw = decodeSnippetPrefix(data)
        else {
            return nil
        }
        return sanitizedSnippet(from: raw)
    }

    private static func decodeSnippetPrefix(_ data: Data) -> String? {
        if case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data) {
            return decoded.textNormalizedLF
        }
        // A 4KB prefix read may split a multi-byte UTF-8 character at the boundary.
        for trim in 1...min(3, data.count) {
            let slice = data.dropLast(trim)
            if let text = String(data: Data(slice), encoding: .utf8) {
                return text
            }
        }
        return nil
    }

    static func sanitizedSnippet(from markdown: String) -> String? {
        var text = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // Strip YAML frontmatter when present
        if text.hasPrefix("---\n") {
            let searchStart = text.index(text.startIndex, offsetBy: 4)
            if let endRange = text.range(of: "\n---\n", range: searchStart..<text.endIndex) {
                text = String(text[endRange.upperBound...])
            } else if text.hasSuffix("\n---") {
                text = ""
            }
        }
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { line -> String in
                var trimmed = line.trimmingCharacters(in: .whitespaces)
                while trimmed.hasPrefix("#") { trimmed.removeFirst() }
                if trimmed.hasPrefix(">") { trimmed.removeFirst() }
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { trimmed = String(trimmed.dropFirst(2)) }
                return trimmed.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }

        let joined = lines.joined(separator: " ")
        guard !joined.isEmpty else { return nil }
        if joined.count <= maxSnippetLength {
            return joined
        }
        let endIdx = joined.index(joined.startIndex, offsetBy: maxSnippetLength)
        return String(joined[..<endIdx]).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func relativeFolderPath(for url: URL, workspaceRoot: URL?) -> String? {
        guard let root = workspaceRoot?.standardizedFileURL.path else { return nil }
        let folderPath = url.standardizedFileURL.deletingLastPathComponent().path
        guard folderPath.hasPrefix(root) else { return nil }
        var relative = String(folderPath.dropFirst(root.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        return relative.isEmpty ? nil : relative
    }

    private static func utType(for kind: LeafspanDocumentKind) -> UTType {
        switch kind {
        case .markdown:
            return .plainText
        case .pdf:
            return .pdf
        case .handwritten, .mindMap:
            return .data
        case .image:
            return .image
        case .folder:
            return .folder
        case .other:
            return .item
        }
    }

    private static func localizedKindLabel(for kind: LeafspanDocumentKind) -> String {
        switch kind {
        case .markdown:
            return String(localized: "Markdown Note")
        case .pdf:
            return String(localized: "PDF")
        case .handwritten:
            return String(localized: "Notebook")
        case .mindMap:
            return String(localized: "Mind Map")
        case .image:
            return String(localized: "Image")
        case .folder:
            return String(localized: "Folder")
        case .other:
            return String(localized: "Document")
        }
    }
}

@MainActor
final class IPadCoreSpotlightIndexer: ObservableObject {
    static let indexingEnabledKey = "leafspan.ipad.spotlightIndexingEnabled"
    static let indexedIdentifiersKey = "leafspan.ipad.spotlightIndexedIdentifiers"
    static let pendingClearKey = "leafspan.ipad.spotlightPendingIndexClear"

    @Published private(set) var isIndexingEnabled: Bool
    @Published private(set) var indexedCount: Int = 0
    @Published private(set) var isPausedForPrivacy: Bool = false
    @Published private(set) var hasPendingIndexClear: Bool = false

    private let client: IPadSpotlightIndexClient
    private let defaults: UserDefaults
    private var indexedSignatures: [String: IPadSpotlightItemSignature] = [:]
    private var contentRevisionsByIdentifier: [String: UInt64] = [:]
    private var persistedIdentifiers: Set<String>
    private var sessionPurgedLockedIdentifiers: Set<String> = []
    private let snippetProvider: (@Sendable (URL) -> String?)?
    private var syncGeneration: UInt64 = 0

    init(
        client: IPadSpotlightIndexClient = SystemSpotlightIndexClient(),
        defaults: UserDefaults = .standard,
        snippetProvider: (@Sendable (URL) -> String?)? = IPadSpotlightItemBuilder.defaultSnippet
    ) {
        self.client = client
        self.defaults = defaults
        self.snippetProvider = snippetProvider
        let persisted = Set(defaults.stringArray(forKey: Self.indexedIdentifiersKey) ?? [])
        self.persistedIdentifiers = persisted
        self.hasPendingIndexClear = defaults.bool(forKey: Self.pendingClearKey)
        self.indexedCount = persisted.count
        if defaults.object(forKey: Self.indexingEnabledKey) == nil {
            self.isIndexingEnabled = true
        } else {
            self.isIndexingEnabled = defaults.bool(forKey: Self.indexingEnabledKey)
        }
    }

    func setIndexingEnabled(_ enabled: Bool) {
        isIndexingEnabled = enabled
        defaults.set(enabled, forKey: Self.indexingEnabledKey)
    }

    func markDocumentContentUpdated(at url: URL) {
        let identifier = IPadSpotlightIdentifierCodec.identifier(for: url)
        contentRevisionsByIdentifier[identifier, default: 0] &+= 1
    }

    func syncDocuments(
        _ documents: [LeafspanDocument],
        workspaceRoot: URL?,
        appLockEnabled: Bool,
        lockedNotePaths: Set<String> = [],
        isFullScanComplete: Bool = true
    ) async {
        syncGeneration &+= 1
        let generation = syncGeneration

        // Privacy linkage: when App Lock is active or user turns off Spotlight indexing,
        // wipe the domain index so note titles and snippets never leak in system search.
        if appLockEnabled || !isIndexingEnabled {
            isPausedForPrivacy = appLockEnabled
            await performClearIndex(generation: generation)
            return
        }
        isPausedForPrivacy = false

        await retryPendingIndexClearIfNeeded(generation: generation)
        guard generation == syncGeneration else { return }

        let (nextSignatures, pendingDocs) = collectCandidates(
            from: documents,
            lockedNotePaths: lockedNotePaths
        )
        let lockedIdentifiers = Set(
            lockedNotePaths.map { IPadSpotlightIdentifierCodec.identifier(for: URL(fileURLWithPath: $0)) }
        )
        let removedIdentifiers = computeRemovedIdentifiers(
            lockedIdentifiers: lockedIdentifiers,
            nextSignatures: nextSignatures,
            lockedNotePaths: lockedNotePaths,
            isFullScanComplete: isFullScanComplete
        )

        let toIndex = await buildSearchableItems(for: pendingDocs, workspaceRoot: workspaceRoot)
        guard generation == syncGeneration else { return }

        guard await applyRemovedIdentifiers(
            removedIdentifiers,
            lockedIdentifiers: lockedIdentifiers,
            generation: generation
        ) else {
            return
        }

        await indexAndCommit(
            toIndex,
            nextSignatures: nextSignatures,
            isFullScanComplete: isFullScanComplete,
            generation: generation
        )
    }

    private func retryPendingIndexClearIfNeeded(generation: UInt64) async {
        guard hasPendingIndexClear else { return }
        do {
            try await client.deleteSearchableItems(withDomainIdentifiers: [IPadSpotlightIdentifierCodec.domainIdentifier])
            guard generation == syncGeneration else { return }
            clearTrackedIndexState()
            setPendingIndexClear(false)
        } catch {
            // Retain hasPendingIndexClear so subsequent syncs or clearIndex keep retrying.
        }
    }

    private func collectCandidates(
        from documents: [LeafspanDocument],
        lockedNotePaths: Set<String>
    ) -> ([String: IPadSpotlightItemSignature], [LeafspanDocument]) {
        var nextSignatures: [String: IPadSpotlightItemSignature] = [:]
        var pendingDocs: [LeafspanDocument] = []
        for doc in documents where doc.kind.opensInsideLeafspan {
            if IPadLockedNotePrivacyPolicy.isProtectedURL(doc.url, protectedPaths: lockedNotePaths)
                || IPadSpotlightItemBuilder.isSymbolicLink(at: doc.url) {
                continue
            }
            let identifier = IPadSpotlightIdentifierCodec.identifier(for: doc.url)
            let signature = IPadSpotlightItemSignature(
                modifiedAt: doc.modifiedAt,
                name: doc.name,
                kind: doc.kind,
                contentRevision: contentRevisionsByIdentifier[identifier] ?? 0
            )
            nextSignatures[identifier] = signature
            if indexedSignatures[identifier] != signature {
                pendingDocs.append(doc)
            }
        }
        return (nextSignatures, pendingDocs)
    }

    private func computeRemovedIdentifiers(
        lockedIdentifiers: Set<String>,
        nextSignatures: [String: IPadSpotlightItemSignature],
        lockedNotePaths: Set<String>,
        isFullScanComplete: Bool
    ) -> [String] {
        let knownIdentifiers = Set(indexedSignatures.keys).union(persistedIdentifiers)
        var removedSet = Set<String>()
        if isFullScanComplete {
            removedSet.formUnion(knownIdentifiers.subtracting(nextSignatures.keys))
        } else {
            // Avoid pruning subfolder entries during shallow Phase 1 startup scans,
            // while still purging explicitly locked notes and their conflict, placeholder,
            // and symlink variants immediately.
            for identifier in knownIdentifiers {
                if lockedIdentifiers.contains(identifier) {
                    removedSet.insert(identifier)
                } else if let fileURL = IPadSpotlightIdentifierCodec.fileURL(from: identifier),
                          IPadLockedNotePrivacyPolicy.isProtectedURL(fileURL, protectedPaths: lockedNotePaths)
                              || IPadSpotlightItemBuilder.isSymbolicLink(at: fileURL) {
                    removedSet.insert(identifier)
                }
            }
        }
        removedSet.formUnion(lockedIdentifiers.subtracting(sessionPurgedLockedIdentifiers))
        return Array(removedSet).sorted()
    }

    private func buildSearchableItems(
        for pendingDocs: [LeafspanDocument],
        workspaceRoot: URL?
    ) async -> [CSSearchableItem] {
        guard !pendingDocs.isEmpty else { return [] }
        let provider = snippetProvider
        return await Task.detached(priority: .utility) {
            pendingDocs.compactMap { doc in
                IPadSpotlightItemBuilder.buildItem(
                    for: doc,
                    workspaceRoot: workspaceRoot,
                    snippetProvider: provider
                )
            }
        }.value
    }

    private func applyRemovedIdentifiers(
        _ removedIdentifiers: [String],
        lockedIdentifiers: Set<String>,
        generation: UInt64
    ) async -> Bool {
        if !removedIdentifiers.isEmpty {
            do {
                try await client.deleteSearchableItems(withIdentifiers: removedIdentifiers)
                guard generation == syncGeneration else { return false }
                for id in removedIdentifiers {
                    indexedSignatures.removeValue(forKey: id)
                    persistedIdentifiers.remove(id)
                }
                persistIdentifiersSnapshot()
                indexedCount = persistedIdentifiers.count
            } catch {
                // Keep known identifiers intact so the next sync retries deleting stale/locked items.
                return false
            }
        }
        sessionPurgedLockedIdentifiers = sessionPurgedLockedIdentifiers
            .union(lockedIdentifiers)
            .intersection(lockedIdentifiers)
        return true
    }

    private func indexAndCommit(
        _ toIndex: [CSSearchableItem],
        nextSignatures: [String: IPadSpotlightItemSignature],
        isFullScanComplete: Bool,
        generation: UInt64
    ) async {
        do {
            if !toIndex.isEmpty {
                try await client.indexSearchableItems(toIndex)
                guard generation == syncGeneration else { return }
            }
            commitIndexedState(
                nextSignatures: nextSignatures,
                isFullScanComplete: isFullScanComplete
            )
        } catch {
            // Leave remaining signature cache untouched so next sync retries indexing cleanly.
        }
    }

    func clearIndex() async {
        syncGeneration &+= 1
        let generation = syncGeneration
        await performClearIndex(generation: generation)
    }

    private func performClearIndex(generation: UInt64) async {
        do {
            try await client.deleteSearchableItems(withDomainIdentifiers: [IPadSpotlightIdentifierCodec.domainIdentifier])
            guard generation == syncGeneration else { return }
            clearTrackedIndexState()
            setPendingIndexClear(false)
        } catch {
            guard generation == syncGeneration else { return }
            // Preserve persisted/signature tracking so we never report a false-clean state
            // while stale Spotlight items may still be searchable, and retry on next sync.
            setPendingIndexClear(true)
            indexedCount = Set(indexedSignatures.keys).union(persistedIdentifiers).count
        }
    }

    private func commitIndexedState(
        nextSignatures: [String: IPadSpotlightItemSignature],
        isFullScanComplete: Bool
    ) {
        let nextPersisted: Set<String>
        if isFullScanComplete {
            indexedSignatures = nextSignatures
            nextPersisted = Set(nextSignatures.keys)
        } else {
            for (id, sig) in nextSignatures {
                indexedSignatures[id] = sig
            }
            nextPersisted = persistedIdentifiers.union(nextSignatures.keys)
        }
        if nextPersisted != persistedIdentifiers {
            persistedIdentifiers = nextPersisted
            persistIdentifiersSnapshot()
        }
        indexedCount = persistedIdentifiers.count
    }

    private func clearTrackedIndexState() {
        indexedSignatures.removeAll()
        persistedIdentifiers.removeAll()
        sessionPurgedLockedIdentifiers.removeAll()
        defaults.removeObject(forKey: Self.indexedIdentifiersKey)
        indexedCount = 0
    }

    private func persistIdentifiersSnapshot() {
        if persistedIdentifiers.isEmpty {
            defaults.removeObject(forKey: Self.indexedIdentifiersKey)
        } else {
            defaults.set(Array(persistedIdentifiers).sorted(), forKey: Self.indexedIdentifiersKey)
        }
    }

    private func setPendingIndexClear(_ pending: Bool) {
        hasPendingIndexClear = pending
        if pending {
            defaults.set(true, forKey: Self.pendingClearKey)
        } else {
            defaults.removeObject(forKey: Self.pendingClearKey)
        }
    }
}
