import Foundation
import LeafspanShared

/// One raw-Markdown semantic projection for a single document revision.
///
/// This is derived session state only. The Markdown string remains the sole
/// content authority. Preview rendering intentionally keeps its own transformed
/// snapshot because math/PDF-link preprocessing is presentation-specific.
struct MarkdownSemanticSnapshot: Sendable {
    struct Key: Hashable, Sendable {
        let identity: String
        let revision: UInt64
    }

    let key: Key
    let codeLines: [Bool]
    let headings: [MarkdownOutlineHeading]
    let nodes: [MindMapNode]
    let lineStartOffsets: [Int]
    let rawPreviewSectionStartLines: [Int]
    let nodePresentations: [Int: MindMapNodePresentation]
    let parentNodeIDs: Set<Int>
    let knowledgeLinks: [MindMapLink]

    static func build(
        identity: String,
        revision: UInt64,
        source: String
    ) -> MarkdownSemanticSnapshot? {
        guard !Task.isCancelled else { return nil }

        // Nodes are the most expensive shared structural projection. Downstream
        // scanners receive them explicitly so they never build a second outline.
        let nodes = MindMapOutline.nodes(in: source)
        guard !Task.isCancelled else { return nil }

        let codeLines = MindMapOutline.blockCodeLineFlags(
            in: source,
            nodes: nodes
        )
        guard !Task.isCancelled else { return nil }

        let headings = MarkdownOutline.headings(
            in: source,
            codeLines: codeLines
        )
        guard !Task.isCancelled else { return nil }

        let lineStartOffsets = MindMapOutline.lineStartOffsets(in: source)
        guard !Task.isCancelled else { return nil }

        let rawPreviewSectionStartLines = MarkdownOutline.previewSectionStartLines(
            in: source,
            codeLines: codeLines
        )
        guard !Task.isCancelled else { return nil }

        let nodePresentations = MindMapOutline.presentations(
            in: source,
            nodes: nodes
        )
        guard !Task.isCancelled else { return nil }

        let parentNodeIDs = MindMapOutline.parentIDs(in: nodes)
        guard !Task.isCancelled else { return nil }

        let knowledgeLinks = MindMapOutline.knowledgeLinks(
            in: source,
            nodes: nodes
        )
        guard !Task.isCancelled else { return nil }

        return MarkdownSemanticSnapshot(
            key: .init(identity: identity, revision: revision),
            codeLines: codeLines,
            headings: headings,
            nodes: nodes,
            lineStartOffsets: lineStartOffsets,
            rawPreviewSectionStartLines: rawPreviewSectionStartLines,
            nodePresentations: nodePresentations,
            parentNodeIDs: parentNodeIDs,
            knowledgeLinks: knowledgeLinks
        )
    }
}


/// Cross-window cost-budgeted LRU + in-flight coalesced store for
/// `MarkdownSemanticSnapshot` so multiple macOS windows/panes viewing the same
/// document revision reuse one semantic projection without duplicate parsing.
final class SharedMarkdownSemanticSnapshotStore: @unchecked Sendable {
    static let shared = SharedMarkdownSemanticSnapshotStore()

    private struct ContentKey: Hashable, Sendable {
        let identity: String
        let utf8Count: Int
        let contentHash: UInt64
    }

    private let cache = LeafspanCostLRU<ContentKey, MarkdownSemanticSnapshot>(
        maxCostBytes: 16 * 1024 * 1024,
        maxCount: 32
    )
    private let coalescer = LeafspanInFlightCoalescer<ContentKey, MarkdownSemanticSnapshot?>()

    private init() {
        LeafspanResourceGovernor.shared.registerCache(id: "macos_semantic_snapshot") { [weak self] scale in
            guard let self else { return }
            self.cache.trim(toFraction: scale)
            if scale <= 0 {
                self.coalescer.cancelAll()
            }
        }
    }

    func cached(identity: String, revision: UInt64, source: String) -> MarkdownSemanticSnapshot? {
        let contentKey = makeContentKey(identity: identity, source: source)
        guard let hit = cache.value(forKey: contentKey) else { return nil }
        if hit.key.revision == revision {
            return hit
        }
        return MarkdownSemanticSnapshot(
            key: .init(identity: identity, revision: revision),
            codeLines: hit.codeLines,
            headings: hit.headings,
            nodes: hit.nodes,
            lineStartOffsets: hit.lineStartOffsets,
            rawPreviewSectionStartLines: hit.rawPreviewSectionStartLines,
            nodePresentations: hit.nodePresentations,
            parentNodeIDs: hit.parentNodeIDs,
            knowledgeLinks: hit.knowledgeLinks
        )
    }

    func snapshot(
        identity: String,
        revision: UInt64,
        source: String
    ) async -> MarkdownSemanticSnapshot? {
        if let hit = cached(identity: identity, revision: revision, source: source) {
            return hit
        }
        let contentKey = makeContentKey(identity: identity, source: source)
        let built = await coalescer.run(key: contentKey, priority: .userInitiated) { [weak self] in
            guard let snap = MarkdownSemanticSnapshot.build(
                identity: identity,
                revision: revision,
                source: source
            ) else {
                return nil
            }
            let estimatedCost = max(
                1024,
                source.utf8.count
                    + snap.nodes.count * 256
                    + snap.headings.count * 128
                    + snap.knowledgeLinks.count * 128
            )
            self?.cache.insert(snap, forKey: contentKey, costBytes: estimatedCost)
            return snap
        }
        guard let built else { return nil }
        if built.key.revision == revision {
            return built
        }
        return MarkdownSemanticSnapshot(
            key: .init(identity: identity, revision: revision),
            codeLines: built.codeLines,
            headings: built.headings,
            nodes: built.nodes,
            lineStartOffsets: built.lineStartOffsets,
            rawPreviewSectionStartLines: built.rawPreviewSectionStartLines,
            nodePresentations: built.nodePresentations,
            parentNodeIDs: built.parentNodeIDs,
            knowledgeLinks: built.knowledgeLinks
        )
    }

    func metrics() -> LeafspanCacheMetrics {
        cache.metrics()
    }

    private func makeContentKey(identity: String, source: String) -> ContentKey {
        var hash: UInt64 = 14695981039346656037
        for byte in source.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return ContentKey(
            identity: identity,
            utf8Count: source.utf8.count,
            contentHash: hash
        )
    }
}
