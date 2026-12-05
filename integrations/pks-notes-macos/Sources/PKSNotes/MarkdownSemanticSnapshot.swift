import Foundation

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
