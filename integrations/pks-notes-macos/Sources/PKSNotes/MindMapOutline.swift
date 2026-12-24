import Foundation
import LeafspanShared

/// Read-only outline projection; the Markdown file remains the source of truth.
typealias MindMapNode = LeafspanMindMapNode

typealias MindMapDropPlacement = LeafspanMindMapDropPlacement
typealias MindMapSiblingMoveDirection = LeafspanMindMapSiblingMoveDirection
typealias MindMapMoveOutcome = LeafspanMindMapMoveOutcome
typealias MindMapActionAvailability = LeafspanMindMapActionAvailability

enum MindMapOutline {
    /// Return every node that owns at least one descendant in the complete Markdown projection.
    /// A visible/collapsed layout may omit those descendants, so disclosure affordances must
    /// never derive this fact from the filtered canvas projection.
    static func parentIDs(in nodes: [MindMapNode]) -> Set<Int> {
        LeafspanMindMapProjection.parentIDs(in: nodes)
    }

    /// Escape plain text before embedding it in Markdown structure.
    static func escapeInlineText(_ text: String) -> String {
        let normalizedNewlines = text.replacingOccurrences(of: "\r\n", with: "\n")
        let flattened = normalizedNewlines.components(separatedBy: .newlines)
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let entitySafe = flattened.replacingOccurrences(
            of: #"&(?=[A-Za-z#][A-Za-z0-9#xX]*;)"#,
            with: "&amp;", options: .regularExpression
        )
        let orderedDelimiterOffset: Int? = flattened.range(
            of: #"^\d{1,9}[.)](?=\s)"#,
            options: .regularExpression
        ).flatMap { match in
            let prefixLength = flattened.distance(from: flattened.startIndex, to: match.upperBound)
            return prefixLength > 0 ? prefixLength - 1 : nil
        }
        let markdownPunctuation: Set<Character> = [
            "\\", "`", "*", "_", "{", "}", "[", "]",
            "#", "+", "-", "!", "|", "~"
        ]
        var escaped = ""
        for (index, character) in entitySafe.enumerated() {
            switch character {
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            default:
                let orderedListMarker = index == orderedDelimiterOffset
                if markdownPunctuation.contains(character) || orderedListMarker {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return escaped
    }

    /// Encode a user-visible filename before embedding it in a Markdown link label.
    /// Ampersands are escaped first so entity-like filenames remain literal.
    static func escapeMarkdownLinkLabel(_ label: String) -> String {
        label
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "[", with: "&#91;")
            .replacingOccurrences(of: "]", with: "&#93;")
    }

    private static let markdownLinkDisplayEntities = [
        "&amp;": "&",
        "&lt;": "<",
        "&gt;": ">",
        "&#91;": "[",
        "&#93;": "]"
    ]

    /// Decode one layer only; a filename literally named "&amp;" must display "&amp;".
    static func displayMarkdownLinkLabel(_ label: String) -> String {
        var result = ""
        var cursor = label.startIndex
        while cursor < label.endIndex {
            if label[cursor] == "&",
               let end = label[cursor...].firstIndex(of: ";"),
               let decoded = markdownLinkDisplayEntities[String(label[cursor...end])] {
                result.append(contentsOf: decoded)
                cursor = label.index(after: end)
            } else {
                result.append(label[cursor])
                cursor = label.index(after: cursor)
            }
        }
        return result
    }

    /// One block-code classification shared by the outline, preview and editor.
    /// Reuse the same fence lengths and list-relative indentation rules as the
    /// Mind Map parser instead of maintaining a second Markdown code scanner.
    static func blockCodeLineFlags(
        in markdown: String,
        baseIndent: Int = 0,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [Bool] {
        LeafspanMarkdownBlockClassifier.blockCodeLineFlags(
            in: markdown,
            baseIndent: baseIndent,
            nodes: suppliedNodes
        )
    }

    static func actionAvailability(
        in source: String,
        nodeID: Int
    ) -> MindMapActionAvailability {
        LeafspanMindMapEditing.actionAvailability(
            in: source,
            nodeID: nodeID
        )
    }

    static func nodes(in markdown: String, baseIndent: Int = 0) -> [MindMapNode] {
        LeafspanMindMapProjection.nodes(in: markdown, baseIndent: baseIndent)
    }

    /// Node IDs are canonical Markdown line indexes. Convert them to native UTF-16
    /// ranges only at the editor boundary so Mind Map never owns a second position model.
    static func sourceLineRange(in markdown: String, nodeID: Int) -> NSRange? {
        guard nodes(in: markdown).contains(where: { $0.id == nodeID }) else { return nil }
        return MarkdownOutline.lineRange(in: markdown, lineIndex: nodeID)
    }

    /// UTF-16 offsets for each Markdown line start, shared by caret-to-node mapping.
    /// Build once with the background outline projection; selection changes then use binary search.
    static func lineStartOffsets(in markdown: String) -> [Int] {
        LeafspanMindMapProjection.lineStartOffsets(in: markdown)
    }

    static func caretRange(atNodeID nodeID: Int, lineStartOffsets: [Int]) -> NSRange? {
        LeafspanMindMapProjection.caretRange(
            atNodeID: nodeID,
            lineStartOffsets: lineStartOffsets
        )
    }

    static func nodeID(
        atUTF16Offset offset: Int,
        lineStartOffsets: [Int],
        nodes: [MindMapNode]
    ) -> Int? {
        LeafspanMindMapProjection.nodeID(
            atUTF16Offset: offset,
            lineStartOffsets: lineStartOffsets,
            nodes: nodes
        )
    }

    static func nodeID(atUTF16Offset offset: Int, in markdown: String) -> Int? {
        LeafspanMindMapProjection.nodeID(
            atUTF16Offset: offset,
            in: markdown
        )
    }

    /// PDF citations must remain active Markdown links, never code literals.
    /// Match the outline parser's fenced-block rules and the link parser's
    /// escaped-backtick handling at the editor's UTF-16 insertion boundary.
    static func isInsideCode(in markdown: String, at offset: Int) -> Bool {
        MindMapLinkScanner.isInsideCode(in: markdown, at: offset)
    }

    /// Create a usable map from an empty Markdown file without a secondary map store.
    static func createMap(title: String = "New Mind Map") -> String {
        LeafspanMindMapEditing.createMap(title: title)
    }

    static func listContinuationIndent(in source: String, nodeID: Int) -> Int? {
        LeafspanMindMapEditing.listContinuationIndent(
            in: source,
            nodeID: nodeID
        )
    }

    static func isListNode(in source: String, nodeID: Int) -> Bool {
        LeafspanMindMapEditing.isListNode(
            in: source,
            nodeID: nodeID
        )
    }

    /// Return/Enter creates a sibling after the whole selected subtree.
    /// Headings keep their level; list items keep their indentation.
    static func addSibling(
        in source: String,
        nodeID: Int,
        title: String = "New idea"
    ) -> String? {
        LeafspanMindMapEditing.addSibling(
            in: source,
            nodeID: nodeID,
            title: title
        )
    }

    static func addSiblingWithOutcome(
        in source: String,
        nodeID: Int,
        title: String = "New idea",
        cachedNodes: [MindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> (source: String, nodeID: Int)? {
        LeafspanMindMapEditing.addSiblingWithOutcome(
            in: source,
            nodeID: nodeID,
            title: title,
            cachedNodes: cachedNodes,
            cachedLineStartOffsets: cachedLineStartOffsets
        )
    }

    static func rename(
        in source: String,
        nodeID: Int,
        to name: String,
        cachedNodes: [MindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> String? {
        LeafspanMindMapEditing.rename(
            in: source,
            nodeID: nodeID,
            to: name,
            cachedNodes: cachedNodes,
            cachedLineStartOffsets: cachedLineStartOffsets
        )
    }

    static func deleteLeaf(in source: String, nodeID: Int) -> String? {
        LeafspanMindMapEditing.deleteLeaf(
            in: source,
            nodeID: nodeID
        )
    }

    /// Map transient collapsed-node IDs from one parsed Markdown projection
    /// to the next. The Markdown text remains the only identity authority.
    static func lineIndexMap(
        from oldNodes: [MindMapNode],
        to newNodes: [MindMapNode]
    ) -> [Int: Int] {
        LeafspanMindMapProjection.lineIndexMap(
            from: oldNodes,
            to: newNodes
        )
    }

    /// One branch-deletion entry point for the Markdown-backed map.
    static func deleteNodeSubtree(in source: String, nodeID: Int) -> String? {
        LeafspanMindMapEditing.deleteNodeSubtree(
            in: source,
            nodeID: nodeID
        )
    }

    static func addChild(
        in source: String,
        parentID: Int,
        title: String = "New idea"
    ) -> String? {
        LeafspanMindMapEditing.addChild(
            in: source,
            parentID: parentID,
            title: title
        )
    }

    static func addChildWithOutcome(
        in source: String,
        parentID: Int,
        title: String = "New idea",
        cachedNodes: [MindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> (source: String, nodeID: Int)? {
        LeafspanMindMapEditing.addChildWithOutcome(
            in: source,
            parentID: parentID,
            title: title,
            cachedNodes: cachedNodes,
            cachedLineStartOffsets: cachedLineStartOffsets
        )
    }

    static func shiftNodeSubtree(
        in source: String,
        nodeID: Int,
        deeper: Bool
    ) -> String? {
        LeafspanMindMapEditing.shiftNodeSubtree(
            in: source,
            nodeID: nodeID,
            deeper: deeper
        )
    }

    static func moveNodeToAdjacentSibling(
        in source: String,
        nodeID: Int,
        direction: MindMapSiblingMoveDirection
    ) -> MindMapMoveOutcome? {
        LeafspanMindMapEditing.moveNodeToAdjacentSibling(
            in: source,
            nodeID: nodeID,
            direction: direction
        )
    }

    static func moveNodeSubtree(
        in source: String,
        nodeID: Int,
        asChildOf targetID: Int
    ) -> String? {
        LeafspanMindMapEditing.moveNodeSubtree(
            in: source,
            nodeID: nodeID,
            asChildOf: targetID
        )
    }

    static func moveNodeSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        asChildOf targetID: Int
    ) -> MindMapMoveOutcome? {
        LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: nodeID,
            asChildOf: targetID
        )
    }

    static func moveNodeSubtreeWithOutcome(
        in source: String,
        nodeID: Int,
        relativeTo targetID: Int,
        placement: MindMapDropPlacement
    ) -> MindMapMoveOutcome? {
        LeafspanMindMapEditing.moveNodeSubtreeWithOutcome(
            in: source,
            nodeID: nodeID,
            relativeTo: targetID,
            placement: placement
        )
    }

    // MARK: - Link & presentation facade

    static func links(in title: String) -> [MindMapLink] {
        MindMapLinkScanner.links(in: title)
    }

    static func titleForInlineEditing(_ rawTitle: String) -> String {
        MindMapLinkScanner.titleForInlineEditing(rawTitle)
    }

    static func renameInlineTitle(
        in source: String,
        nodeID: Int,
        to label: String,
        cachedNodes: [MindMapNode]? = nil,
        cachedLineStartOffsets: [Int]? = nil
    ) -> String? {
        MindMapLinkScanner.renameInlineTitle(
            in: source,
            nodeID: nodeID,
            to: label,
            cachedNodes: cachedNodes,
            cachedLineStartOffsets: cachedLineStartOffsets
        )
    }

    static func previewMarkdown(in source: String) -> String {
        MindMapLinkScanner.previewMarkdown(in: source)
    }

    static func retargetLinks(
        in source: String,
        from oldTarget: String,
        to newTarget: String,
        includeImages: Bool = false
    ) -> String? {
        MindMapLinkScanner.retargetLinks(
            in: source,
            from: oldTarget,
            to: newTarget,
            includeImages: includeImages
        )
    }

    static func linkOccurrences(
        in markdown: String,
        includeImages: Bool = false,
        baseIndent: Int = 0,
        includeContext: Bool = false,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [MarkdownLinkOccurrence] {
        MindMapLinkScanner.linkOccurrences(
            in: markdown,
            includeImages: includeImages,
            baseIndent: baseIndent,
            includeContext: includeContext,
            nodes: suppliedNodes
        )
    }

    static func presentation(for title: String) -> MindMapNodePresentation {
        MindMapLinkScanner.presentation(for: title)
    }

    static func presentations(
        in markdown: String,
        nodes: [MindMapNode]
    ) -> [Int: MindMapNodePresentation] {
        MindMapLinkScanner.presentations(in: markdown, nodes: nodes)
    }

    static func appendBlockToNodeBody(
        _ block: String,
        in source: String,
        nodeID: Int
    ) -> String? {
        MindMapLinkScanner.appendBlockToNodeBody(block, in: source, nodeID: nodeID)
    }

    static func appendMarkdownLinkToNodeBody(
        _ markdownLink: String,
        in source: String,
        nodeID: Int
    ) -> String? {
        MindMapLinkScanner.appendMarkdownLinkToNodeBody(markdownLink, in: source, nodeID: nodeID)
    }

    static func appendWikiLink(
        in source: String,
        nodeID: Int,
        target: String,
        label: String
    ) -> String? {
        MindMapLinkScanner.appendWikiLink(
            in: source,
            nodeID: nodeID,
            target: target,
            label: label
        )
    }

    static func knowledgeLinks(
        in markdown: String,
        nodes suppliedNodes: [MindMapNode]? = nil
    ) -> [MindMapLink] {
        MindMapLinkScanner.knowledgeLinks(in: markdown, nodes: suppliedNodes)
    }
}
