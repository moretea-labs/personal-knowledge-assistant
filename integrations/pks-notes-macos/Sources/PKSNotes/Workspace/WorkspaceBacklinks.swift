import Foundation
import LeafspanShared
import Darwin
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OSLog

struct NoteBacklinkLocation: Identifiable, Equatable, Sendable {
    let lineIndex: Int
    let count: Int
    let context: String

    init(lineIndex: Int, count: Int, context: String = "") {
        self.lineIndex = lineIndex
        self.count = count
        self.context = context
    }

    var id: Int { lineIndex }
}

struct NoteBacklink: Identifiable, Equatable, Sendable {
    let source: URL
    let sourceStamp: WorkspaceFileStamp
    let locations: [NoteBacklinkLocation]

    var id: String { source.path }
    var title: String { source.deletingPathExtension().lastPathComponent }
    var count: Int { locations.reduce(0) { $0 + $1.count } }
}

struct BacklinkScanResult: Equatable {
    let backlinks: [NoteBacklink]
    let skippedDatalessFiles: Int
    let skippedUnavailableFiles: Int
}

/// Transient projection of the complete vault file index for link resolution.
/// Markdown/filesystem data remains authoritative; this only removes repeated
/// O(N) filter/map/grouping work from every backlink scan and link activation.
struct WorkspaceLinkCandidateIndex: Sendable {
    let markdownFiles: [URL]
    let byBasename: [String: [URL]]

    init(markdownFiles: [URL]) {
        var standardized: [URL] = []
        standardized.reserveCapacity(markdownFiles.count)
        var grouped: [String: [URL]] = [:]
        grouped.reserveCapacity(markdownFiles.count)

        for url in markdownFiles {
            let normalized = url.standardizedFileURL
            standardized.append(normalized)
            grouped[normalized.deletingPathExtension().lastPathComponent, default: []].append(normalized)
        }

        self.markdownFiles = standardized
        self.byBasename = grouped
    }

    static let empty = WorkspaceLinkCandidateIndex(markdownFiles: [])
}

/// Complete-vault session index shared by Quick Open, link activation,
/// relationship presentation and backlink matching.
///
/// The filesystem remains authoritative. This snapshot only centralizes the
/// candidate set and resolution semantics so features never build competing
/// basename/path indexes.
struct WorkspaceFileIndexSnapshot: Sendable {
    let root: URL
    let quickOpenEntries: [NoteTreePresentation.QuickOpenEntry]
    let linkCandidates: WorkspaceLinkCandidateIndex
    let attachmentFilesByLowercaseFilename: [String: [URL]]

    init(
        root: URL,
        quickOpenEntries: [NoteTreePresentation.QuickOpenEntry],
        linkCandidates: WorkspaceLinkCandidateIndex
    ) {
        self.root = root.standardizedFileURL
        self.quickOpenEntries = quickOpenEntries
        self.linkCandidates = linkCandidates
        var attachments: [String: [URL]] = [:]
        for entry in quickOpenEntries {
            let url = entry.item.url.standardizedFileURL
            let ext = url.pathExtension.lowercased()
            guard ext == "leafnote" || ext == "pdf" else { continue }
            attachments[url.lastPathComponent.lowercased(), default: []].append(url)
        }
        self.attachmentFilesByLowercaseFilename = attachments
    }

    init(
        root: URL,
        quickOpenEntries: [NoteTreePresentation.QuickOpenEntry] = [],
        markdownFiles: [URL]
    ) {
        self.init(
            root: root,
            quickOpenEntries: quickOpenEntries,
            linkCandidates: WorkspaceLinkCandidateIndex(markdownFiles: markdownFiles)
        )
    }

    var markdownFiles: [URL] { linkCandidates.markdownFiles }

    func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return quickOpenEntries.contains {
            $0.item.url.standardizedFileURL.path == path
        }
    }

    func applying(_ mutation: WorkspacePathMutation) -> WorkspaceFileIndexSnapshot {
        var changed = false
        let entries = quickOpenEntries.map { entry in
            guard let rebased = mutation.rebased(entry.item.url) else { return entry }
            changed = true
            return NoteTreePresentation.QuickOpenEntry(
                item: NoteItem(url: rebased, children: nil),
                insertionOrder: entry.insertionOrder
            )
        }
        return changed ? rebuilding(entries) : self
    }

    func removing(_ removal: WorkspacePathRemoval) -> WorkspaceFileIndexSnapshot {
        let entries = quickOpenEntries.filter { !removal.contains($0.item.url) }
        return entries.count == quickOpenEntries.count ? self : rebuilding(entries)
    }

    func adding(_ urls: [URL]) -> WorkspaceFileIndexSnapshot {
        guard !urls.isEmpty else { return self }
        var entries = quickOpenEntries
        var seen = Set(entries.map { $0.item.url.standardizedFileURL.path })
        var nextOrder = (entries.map(\.insertionOrder).max() ?? -1) + 1
        var changed = false
        for raw in urls {
            let url = raw.standardizedFileURL
            guard WorkspaceFiles.contains(url, in: root),
                  seen.insert(url.path).inserted else { continue }
            entries.append(.init(
                item: NoteItem(url: url, children: nil),
                insertionOrder: nextOrder
            ))
            nextOrder += 1
            changed = true
        }
        return changed ? rebuilding(entries) : self
    }

    func copyingSubtree(
        from source: URL,
        to destination: URL
    ) -> WorkspaceFileIndexSnapshot {
        let mapping = WorkspacePathMutation(oldURL: source, newURL: destination)
        let copied = quickOpenEntries.compactMap { entry -> URL? in
            mapping.rebased(entry.item.url)
        }
        return adding(copied)
    }

    private func rebuilding(
        _ sourceEntries: [NoteTreePresentation.QuickOpenEntry]
    ) -> WorkspaceFileIndexSnapshot {
        var entries = sourceEntries
        NoteTreePresentation.sortQuickOpenEntries(&entries)
        return WorkspaceFileIndexSnapshot(
            root: root,
            quickOpenEntries: entries,
            markdownFiles: entries.compactMap { entry in
                entry.item.isMarkdown ? entry.item.url.standardizedFileURL : nil
            }
        )
    }

    func resolve(_ rawTarget: String, from note: URL) -> URL? {
        if let direct = WorkspaceFiles.resolveLinkedTarget(
            rawTarget,
            from: note,
            in: root,
            candidates: linkCandidates.markdownFiles,
            candidateBasenames: linkCandidates.byBasename
        ) {
            return direct
        }
        guard let localPath = WorkspaceFiles.localLinkPath(rawTarget), !localPath.contains("/") else {
            return nil
        }
        let lowered = localPath.lowercased()
        let ext = URL(fileURLWithPath: localPath).pathExtension.lowercased()
        if ext == "leafnote" || ext == "pdf" {
            if let matches = attachmentFilesByLowercaseFilename[lowered], matches.count == 1 {
                return matches[0]
            }
            return nil
        }
        if ext.isEmpty,
           let matches = attachmentFilesByLowercaseFilename[lowered + ".leafnote"],
           matches.count == 1 {
            return matches[0]
        }
        return nil
    }

    func matches(_ rawTarget: String, from note: URL, target: URL) -> Bool {
        WorkspaceFiles.linkedTargetMatches(
            rawTarget,
            from: note,
            target: target,
            in: root,
            candidateBasenames: linkCandidates.byBasename
        )
    }
}

/// Session-only memoization of raw outgoing Markdown links. The file itself
/// remains authoritative: every lookup validates the existing POSIX stamp and
/// target-specific backlink resolution is still recomputed by WorkspaceBacklinks.
final class WorkspaceBacklinkParseCache: @unchecked Sendable {
    struct Lookup {
        let stamp: WorkspaceFileStamp
        let occurrences: [MarkdownLinkOccurrence]
        let hit: Bool

        var links: [MindMapLink] { occurrences.map(\.link) }
    }

    private final class Node {
        let key: String
        weak var previous: Node?
        var next: Node?

        init(key: String) {
            self.key = key
        }
    }

    private struct Entry {
        let stamp: WorkspaceFileStamp
        let occurrences: [MarkdownLinkOccurrence]
        let node: Node
    }

    private let lock = NSLock()
    private let capacity: Int
    private var entries: [String: Entry] = [:]
    private var leastRecent: Node?
    private var mostRecent: Node?

    init(capacity: Int = 1_024) {
        self.capacity = max(1, capacity)
    }

    private func unlink(_ node: Node) {
        let previous = node.previous
        let next = node.next
        previous?.next = next
        next?.previous = previous
        if leastRecent === node { leastRecent = next }
        if mostRecent === node { mostRecent = previous }
        node.previous = nil
        node.next = nil
    }

    private func markMostRecent(_ node: Node) {
        guard mostRecent !== node else { return }
        unlink(node)
        node.previous = mostRecent
        mostRecent?.next = node
        mostRecent = node
        if leastRecent == nil { leastRecent = node }
    }

    private func removeEntry(forKey key: String) {
        guard let removed = entries.removeValue(forKey: key) else { return }
        unlink(removed.node)
    }

    private func insertEntry(
        key: String,
        stamp: WorkspaceFileStamp,
        occurrences: [MarkdownLinkOccurrence]
    ) {
        if entries[key] == nil, entries.count >= capacity, let victim = leastRecent {
            removeEntry(forKey: victim.key)
        }
        if let existing = entries[key] {
            unlink(existing.node)
        }
        let node = Node(key: key)
        entries[key] = Entry(stamp: stamp, occurrences: occurrences, node: node)
        markMostRecent(node)
    }

    func lookup(_ source: URL) -> Lookup? {
        let url = source.standardizedFileURL
        let key = url.path
        guard let stamp = WorkspaceFiles.fileStamp(url) else { return nil }

        lock.lock()
        if let cached = entries[key] {
            if cached.stamp == stamp {
                markMostRecent(cached.node)
                let occurrences = cached.occurrences
                lock.unlock()
                return Lookup(stamp: stamp, occurrences: occurrences, hit: true)
            }
            removeEntry(forKey: key)
        }
        lock.unlock()

        guard let content = WorkspaceFiles.readDecodedMarkdownSync(at: url)?.textNormalizedLF else { return nil }
        let occurrences = MindMapOutline.linkOccurrences(in: content, includeContext: true)

        // If another editor changed the file while it was being read, use this
        // parse for the current scan but do not memoize it under a stale stamp.
        guard WorkspaceFiles.fileStamp(url) == stamp else {
            return Lookup(stamp: stamp, occurrences: occurrences, hit: false)
        }

        lock.lock()
        insertEntry(key: key, stamp: stamp, occurrences: occurrences)
        lock.unlock()
        return Lookup(stamp: stamp, occurrences: occurrences, hit: false)
    }

    func removeAll() {
        lock.lock()
        entries.removeAll(keepingCapacity: true)
        leastRecent = nil
        mostRecent = nil
        lock.unlock()
    }

    var entryCount: Int {
        lock.lock()
        let count = entries.count
        lock.unlock()
        return count
    }
}

enum WorkspaceBacklinks {
    static func markdownFiles(_ items: [NoteItem]) -> [URL] {
        var result: [URL] = []
        func collect(_ nodes: [NoteItem]) {
            for item in nodes {
                if let children = item.children {
                    collect(children)
                } else if item.isMarkdown {
                    result.append(item.url.standardizedFileURL)
                }
            }
        }
        collect(items)
        return result
    }

    static func scan(
        target: URL,
        root: URL,
        files: [NoteItem],
        candidateIndex: WorkspaceLinkCandidateIndex?,
        parseCache: WorkspaceBacklinkParseCache? = nil
    ) -> BacklinkScanResult {
        let fileIndex = candidateIndex.map {
            WorkspaceFileIndexSnapshot(
                root: root,
                quickOpenEntries: [],
                linkCandidates: $0
            )
        }
        return scan(
            target: target,
            root: root,
            files: files,
            fileIndex: fileIndex,
            parseCache: parseCache
        )
    }

    private enum SourceLinkLoadResult {
        case loaded(stamp: WorkspaceFileStamp, occurrences: [MarkdownLinkOccurrence])
        case skippedDataless
        case skippedUnavailable
    }

    static func scan(
        target: URL,
        root: URL,
        files: [NoteItem],
        fileIndex suppliedFileIndex: WorkspaceFileIndexSnapshot? = nil,
        parseCache: WorkspaceBacklinkParseCache? = nil,
        incrementalIndex: LeafspanIncrementalBacklinkIndex? = nil
    ) -> BacklinkScanResult {
        let target = target.standardizedFileURL
        guard WorkspaceFiles.contains(target, in: root),
              FileManager.default.fileExists(atPath: target.path) else {
            return .init(
                backlinks: [],
                skippedDatalessFiles: 0,
                skippedUnavailableFiles: 0
            )
        }

        let fileIndex = suppliedFileIndex
            ?? WorkspaceFileIndexSnapshot(root: root, markdownFiles: markdownFiles(files))
        let candidates = resolveCandidateSources(
            for: target,
            fileIndex: fileIndex,
            incrementalIndex: incrementalIndex
        )
        var result: [NoteBacklink] = []
        var skippedDatalessFiles = 0
        var skippedUnavailableFiles = 0

        for source in candidates where source != target {
            switch loadLinkOccurrences(from: source, parseCache: parseCache) {
            case .skippedDataless:
                skippedDatalessFiles += 1
            case .skippedUnavailable:
                skippedUnavailableFiles += 1
            case .loaded(let sourceStamp, let occurrences):
                let locations = backlinkLocations(
                    in: occurrences,
                    source: source,
                    target: target,
                    fileIndex: fileIndex
                )
                guard !locations.isEmpty else { continue }
                result.append(.init(source: source, sourceStamp: sourceStamp, locations: locations))
            }
        }

        let backlinks = result.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        return .init(
            backlinks: backlinks,
            skippedDatalessFiles: skippedDatalessFiles,
            skippedUnavailableFiles: skippedUnavailableFiles
        )
    }

    private static func resolveCandidateSources(
        for target: URL,
        fileIndex: WorkspaceFileIndexSnapshot,
        incrementalIndex: LeafspanIncrementalBacklinkIndex?
    ) -> [URL] {
        guard let incrementalIndex else {
            return fileIndex.markdownFiles
        }
        let stampedFiles: [(url: URL, stamp: LeafspanFileStamp)] = fileIndex.markdownFiles.compactMap { url in
            guard !WorkspaceFiles.isDataless(url),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url),
                  let stamp = WorkspaceFiles.fileStamp(url) else { return nil }
            let modifiedTimeInterval = TimeInterval(stamp.modificationSeconds)
                + (TimeInterval(stamp.modificationNanoseconds) / 1_000_000_000.0)
            return (url, LeafspanFileStamp(
                modifiedTimeInterval: modifiedTimeInterval,
                fileSize: stamp.size,
                deviceID: stamp.device,
                inode: stamp.inode
            ))
        }
        _ = incrementalIndex.reconcile(files: stampedFiles)
        let allowed = incrementalIndex.candidateSources(forTarget: target)
        return fileIndex.markdownFiles.filter { allowed.contains($0.standardizedFileURL.path) }
    }

    private static func loadLinkOccurrences(
        from source: URL,
        parseCache: WorkspaceBacklinkParseCache?
    ) -> SourceLinkLoadResult {
        if WorkspaceFiles.isDataless(source) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: source) {
            return .skippedDataless
        }
        if let parseCache {
            guard let cached = parseCache.lookup(source) else {
                return .skippedUnavailable
            }
            return .loaded(stamp: cached.stamp, occurrences: cached.occurrences)
        }
        guard let stamp = WorkspaceFiles.fileStamp(source),
              let content = WorkspaceFiles.readDecodedMarkdownSync(at: source)?.textNormalizedLF else {
            return .skippedUnavailable
        }
        let parsed = MindMapOutline.linkOccurrences(in: content, includeContext: true)
        guard WorkspaceFiles.fileStamp(source) == stamp else {
            return .skippedUnavailable
        }
        return .loaded(stamp: stamp, occurrences: parsed)
    }

    private static func backlinkLocations(
        in occurrences: [MarkdownLinkOccurrence],
        source: URL,
        target: URL,
        fileIndex: WorkspaceFileIndexSnapshot
    ) -> [NoteBacklinkLocation] {
        var lineCounts: [Int: Int] = [:]
        var lineContexts: [Int: String] = [:]
        for occurrence in occurrences where fileIndex.matches(
            occurrence.link.target,
            from: source,
            target: target
        ) {
            lineCounts[occurrence.lineIndex, default: 0] += 1
            if lineContexts[occurrence.lineIndex] == nil {
                lineContexts[occurrence.lineIndex] = occurrence.context
            }
        }
        return lineCounts.keys.sorted().map {
            NoteBacklinkLocation(
                lineIndex: $0,
                count: lineCounts[$0] ?? 0,
                context: lineContexts[$0] ?? ""
            )
        }
    }

    static func find(target: URL, root: URL, files: [NoteItem]) -> [NoteBacklink] {
        scan(target: target, root: root, files: files).backlinks
    }
}

typealias MarkdownAnchorRequest = LeafspanMarkdownAnchorRequest

