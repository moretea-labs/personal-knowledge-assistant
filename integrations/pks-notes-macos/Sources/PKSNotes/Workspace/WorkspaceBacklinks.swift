import Foundation
import Darwin
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OSLog

struct NoteBacklinkLocation: Identifiable, Equatable {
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

struct NoteBacklink: Identifiable, Equatable {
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

struct GlobalFileIndexSnapshot {
    let quickOpenEntries: [NoteTreePresentation.QuickOpenEntry]
    let linkCandidates: WorkspaceLinkCandidateIndex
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

        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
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
        candidateIndex suppliedCandidateIndex: WorkspaceLinkCandidateIndex? = nil,
        parseCache: WorkspaceBacklinkParseCache? = nil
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

        let candidateIndex = suppliedCandidateIndex
            ?? WorkspaceLinkCandidateIndex(markdownFiles: markdownFiles(files))
        let candidates = candidateIndex.markdownFiles
        let candidateBasenames = candidateIndex.byBasename
        var result: [NoteBacklink] = []
        var skippedDatalessFiles = 0
        var skippedUnavailableFiles = 0

        for source in candidates where source != target {
            if WorkspaceFiles.isDataless(source) {
                skippedDatalessFiles += 1
                continue
            }
            let sourceStamp: WorkspaceFileStamp
            let occurrences: [MarkdownLinkOccurrence]
            if let parseCache {
                guard let cached = parseCache.lookup(source) else {
                    skippedUnavailableFiles += 1
                    continue
                }
                sourceStamp = cached.stamp
                occurrences = cached.occurrences
            } else {
                guard let stamp = WorkspaceFiles.fileStamp(source),
                      let content = try? String(contentsOf: source, encoding: .utf8)
                else {
                    skippedUnavailableFiles += 1
                    continue
                }
                let parsed = MindMapOutline.linkOccurrences(in: content, includeContext: true)
                guard WorkspaceFiles.fileStamp(source) == stamp else {
                    skippedUnavailableFiles += 1
                    continue
                }
                sourceStamp = stamp
                occurrences = parsed
            }

            var lineCounts: [Int: Int] = [:]
            var lineContexts: [Int: String] = [:]
            for occurrence in occurrences where WorkspaceFiles.linkedTargetMatches(
                occurrence.link.target,
                from: source,
                target: target,
                in: root,
                candidateBasenames: candidateBasenames
            ) {
                lineCounts[occurrence.lineIndex, default: 0] += 1
                if lineContexts[occurrence.lineIndex] == nil {
                    lineContexts[occurrence.lineIndex] = occurrence.context
                }
            }
            guard !lineCounts.isEmpty else { continue }
            let locations = lineCounts.keys.sorted().map {
                NoteBacklinkLocation(
                    lineIndex: $0,
                    count: lineCounts[$0] ?? 0,
                    context: lineContexts[$0] ?? ""
                )
            }
            result.append(.init(source: source, sourceStamp: sourceStamp, locations: locations))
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

    static func find(target: URL, root: URL, files: [NoteItem]) -> [NoteBacklink] {
        scan(target: target, root: root, files: files).backlinks
    }
}

struct MarkdownAnchorRequest: Equatable {
    let note: URL
    let fragment: String
    let sectionID: Int?
    let sequence: UInt64
}

