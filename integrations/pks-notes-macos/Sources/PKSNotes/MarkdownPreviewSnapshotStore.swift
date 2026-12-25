import Foundation
import LeafspanShared

/// Bounded main-actor LRU cache for parsed Markdown preview snapshots.
/// Stored outside `MarkdownPreviewPane`'s `@State` so document switches (`.id(...)`)
/// and `.md <-> .pdf / .leafnote` transitions reuse parsed sections in O(1) without
/// flashing "Preparing Markdown preview…" or re-parsing unchanged notes.
@MainActor
final class MarkdownPreviewSnapshotStore {
    static let shared = MarkdownPreviewSnapshotStore()

    private struct Entry {
        let snapshot: MarkdownPreviewSnapshot
        let sourceLength: Int
        let sourceHash: Int
    }

    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var maxEntries: Int = 16

    init(maxEntries: Int = 16, registerGovernor: Bool = true) {
        self.maxEntries = max(1, maxEntries)
        if registerGovernor {
            LeafspanResourceGovernor.shared.registerCache(id: "macos_markdown_preview_snapshots") { [weak self] scale in
                Task { @MainActor in
                    guard let self else { return }
                    if scale <= 0 {
                        self.clear()
                    } else {
                        self.resize(maxEntries: max(4, Int(Double(16) * scale)))
                    }
                }
            }
        }
    }

    var count: Int { entries.count }

    func snapshot(
        for identity: String,
        sourceLength: Int,
        sourceHash: Int,
        matchID: String?,
        requiresSectionedNavigation: Bool = false
    ) -> MarkdownPreviewSnapshot? {
        guard !identity.isEmpty,
              let entry = entries[identity],
              entry.sourceLength == sourceLength,
              entry.sourceHash == sourceHash,
              entry.snapshot.canDisplay(identity: identity, matchID: matchID),
              (!requiresSectionedNavigation || entry.snapshot.sectionedForNavigation) else {
            return nil
        }
        touch(identity)
        return entry.snapshot
    }

    func reusableSections(for identity: String) -> [ParsedMarkdownSection] {
        entries[identity]?.snapshot.sections ?? []
    }

    func store(_ snapshot: MarkdownPreviewSnapshot, sourceLength: Int, sourceHash: Int) {
        guard !snapshot.identity.isEmpty else { return }
        entries[snapshot.identity] = Entry(
            snapshot: snapshot,
            sourceLength: sourceLength,
            sourceHash: sourceHash
        )
        touch(snapshot.identity)
        evictIfNeeded()
    }

    func resize(maxEntries: Int) {
        self.maxEntries = max(1, maxEntries)
        evictIfNeeded()
    }

    func clear() {
        entries.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
    }

    private func touch(_ identity: String) {
        order.removeAll { $0 == identity }
        order.append(identity)
    }

    private func evictIfNeeded() {
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}


enum MarkdownPreviewProgressiveHead {
    static let minimumSourceBytes = 8_000
    static let targetSliceBytes = 2_400

    /// Return an initial above-the-fold slice for long uncached documents so the title and
    /// first screen of prose can appear immediately while the full parse completes in the background.
    static func leadingSlice(
        in text: String,
        codeLines suppliedCodeLines: [Bool]? = nil,
        targetBytes: Int = targetSliceBytes
    ) -> String? {
        guard text.utf8.count >= minimumSourceBytes else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let codeLines = suppliedCodeLines ?? MindMapOutline.blockCodeLineFlags(in: text)
        guard lines.count > 16 else { return nil }
        var bytes = 0
        var endIndex = 0
        for (idx, line) in lines.enumerated() {
            bytes += line.utf8.count + 1
            let insideCode = idx < codeLines.count && codeLines[idx]
            if bytes >= targetBytes, !insideCode, line.trimmingCharacters(in: .whitespaces).isEmpty {
                endIndex = idx
                break
            }
        }
        guard endIndex >= 3, endIndex + 1 < lines.count else { return nil }
        return lines[...endIndex].joined(separator: "\n")
    }

    static func prepare(
        rawSource: String,
        identity: String,
        revision: UInt64
    ) async -> MarkdownPreviewSnapshot? {
        guard let headSlice = leadingSlice(in: rawSource) else { return nil }
        let task = Task.detached(priority: .userInitiated) { () -> MarkdownPreviewPreparation? in
            guard !Task.isCancelled else { return nil }
            let compacted = PDFCitationReferenceComposer.compactPDFLinksForPreview(in: headSlice)
            let input = MarkdownMathPreprocessor.transformForPreview(compacted)
            let codeLines = MindMapOutline.blockCodeLineFlags(in: input)
            return Task.isCancelled
                ? nil
                : MarkdownPreviewParsing.preparation(input, match: nil, anchorFragment: nil, codeLines: codeLines)
        }
        guard let headPrep = await task.value, !Task.isCancelled, !headPrep.sections.isEmpty else {
            return nil
        }
        return MarkdownPreviewSnapshot(
            identity: identity,
            revision: revision,
            matchID: nil,
            sections: headPrep.sections,
            sectionedForNavigation: false,
            scrollHeadings: [],
            headingTitles: [:]
        )
    }
}
