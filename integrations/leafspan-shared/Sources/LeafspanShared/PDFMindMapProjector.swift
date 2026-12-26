import Foundation
import PDFKit

/// Lightweight, Sendable representation of a PDF Table-of-Contents outline item.
public struct LeafspanPDFOutlineItem: Equatable, Sendable {
    public let title: String
    public let page: Int?
    public let children: [LeafspanPDFOutlineItem]

    public init(title: String, page: Int? = nil, children: [LeafspanPDFOutlineItem] = []) {
        self.title = title
        self.page = page
        self.children = children
    }
}

/// Options controlling how a PDF's outline and study highlights are projected into a Markdown Mind Map.
public struct LeafspanPDFMindMapProjectionOptions: Equatable, Sendable {
    public var includeOutline: Bool
    public var includeAnnotations: Bool
    public var maxQuoteLength: Int
    public var includeFrontmatter: Bool
    public var tags: [String]

    public init(
        includeOutline: Bool = true,
        includeAnnotations: Bool = true,
        maxQuoteLength: Int = 140,
        includeFrontmatter: Bool = true,
        tags: [String] = ["pdf-mindmap"]
    ) {
        self.includeOutline = includeOutline
        self.includeAnnotations = includeAnnotations
        self.maxQuoteLength = max(32, maxQuoteLength)
        self.includeFrontmatter = includeFrontmatter
        self.tags = tags
    }
}

/// Output of projecting a PDF into Leafspan's canonical Markdown Mind Map outline.
public struct LeafspanPDFMindMapResult: Equatable, Sendable {
    public let title: String
    public let suggestedFilename: String
    public let markdown: String
    public let outlineNodeCount: Int
    public let annotationCount: Int

    public init(
        title: String,
        suggestedFilename: String,
        markdown: String,
        outlineNodeCount: Int,
        annotationCount: Int
    ) {
        self.title = title
        self.suggestedFilename = suggestedFilename
        self.markdown = markdown
        self.outlineNodeCount = outlineNodeCount
        self.annotationCount = annotationCount
    }
}

/// Projects a PDF's outline hierarchy and study highlights/notes into an editable Markdown Mind Map
/// with clickable `#page=N` (or exact source-anchor) backlinks back to the PDF.
public enum LeafspanPDFMindMapProjector {
    /// Extracts a bounded, sanitized outline tree from a `PDFDocument`.
    public static func extractOutline(
        from document: PDFDocument,
        maxDepth: Int = 12,
        maxNodes: Int = 500
    ) -> [LeafspanPDFOutlineItem] {
        guard !document.isLocked, let root = document.outlineRoot else { return [] }
        let nodeCap = max(1, maxNodes)
        var remaining = nodeCap
        let scaledBudget = nodeCap > (Int.max / 8) ? Int.max : nodeCap * 8
        var visitBudget = max(scaledBudget, 2_000)

        func walk(_ node: PDFOutline, depth: Int) -> [LeafspanPDFOutlineItem] {
            guard depth < maxDepth, remaining > 0, visitBudget > 0 else { return [] }
            var items: [LeafspanPDFOutlineItem] = []
            for idx in 0..<node.numberOfChildren {
                guard remaining > 0, visitBudget > 0, let child = node.child(at: idx) else { break }
                visitBudget -= 1
                let rawLabel = (child.label ?? "")
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: .newlines)
                    .joined(separator: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                if rawLabel.isEmpty {
                    // Promote children of unnamed structural wrapper nodes.
                    items.append(contentsOf: walk(child, depth: depth + 1))
                } else {
                    remaining -= 1
                    let pageNumber = resolvePageNumber(for: child, in: document)
                    let nested = remaining > 0 ? walk(child, depth: depth + 1) : []
                    items.append(LeafspanPDFOutlineItem(
                        title: rawLabel,
                        page: pageNumber,
                        children: nested
                    ))
                }
            }
            return items
        }

        return walk(root, depth: 0)
    }

    /// Projects a live `PDFDocument` together with sidecar and embedded PDFKit annotations.
    public static func project(
        document: PDFDocument,
        pdfURL: URL,
        workspaceRoot: URL?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init()
    ) -> LeafspanPDFMindMapResult {
        let title = pdfURL.deletingPathExtension().lastPathComponent
        let pdfKey = LeafspanPDFAnnotationInterop.pdfKey(for: pdfURL, in: workspaceRoot)
        let pdfLinkPath = pdfURL.lastPathComponent

        let outline = options.includeOutline ? extractOutline(from: document) : []

        var allAnnotations: [LeafspanPDFStudyRecord] = []
        if options.includeAnnotations {
            let sidecar = sidecarRecords ?? LeafspanPDFAnnotationInterop.loadSidecarRecords(
                for: pdfURL,
                in: workspaceRoot
            )
            let embedded = LeafspanPDFAnnotationInterop.extractEmbeddedRecords(
                from: document,
                pdfKey: pdfKey,
                excluding: sidecar
            )
            allAnnotations = (sidecar + embedded).sorted { lhs, rhs in
                if lhs.page != rhs.page { return lhs.page < rhs.page }
                return lhs.createdAt < rhs.createdAt
            }
        }

        return project(
            title: title,
            pdfLinkPath: pdfLinkPath,
            outline: outline,
            annotations: allAnnotations,
            options: options
        )
    }

    /// Pure deterministic projection from outline items and study annotations into Leafspan's
    /// canonical Markdown Mind Map outline (`# Root` + nested `- Branch` + `> Note` blockquotes).
    public static func project(
        title: String,
        pdfLinkPath: String,
        outline: [LeafspanPDFOutlineItem],
        annotations: [LeafspanPDFStudyRecord],
        options: LeafspanPDFMindMapProjectionOptions = .init()
    ) -> LeafspanPDFMindMapResult {
        let cleanTitle = sanitizeSingleLine(title).isEmpty ? "PDF Mind Map" : sanitizeSingleLine(title)
        let safeFilename = sanitizedFilename(baseTitle: cleanTitle)
        let encodedTarget = encodeMarkdownLinkTarget(pdfLinkPath)

        let activeOutline = options.includeOutline ? outline : []
        let activeAnnotations = options.includeAnnotations
            ? annotations.sorted { lhs, rhs in
                if lhs.page != rhs.page { return lhs.page < rhs.page }
                return lhs.createdAt < rhs.createdAt
            }
            : []

        var lines: [String] = []
        if options.includeFrontmatter {
            appendFrontmatter(pdfLinkPath: pdfLinkPath, options: options, into: &lines)
        }

        lines.append("# \(escapeInlineText(cleanTitle))")

        let outlineCount = countNodes(in: activeOutline)

        if !activeOutline.isEmpty {
            appendOutlineSection(
                outline: activeOutline,
                annotations: activeAnnotations,
                encodedTarget: encodedTarget,
                maxQuoteLength: options.maxQuoteLength,
                into: &lines
            )
        } else if !activeAnnotations.isEmpty {
            appendPageGroupedAnnotations(
                activeAnnotations,
                encodedTarget: encodedTarget,
                maxQuoteLength: options.maxQuoteLength,
                into: &lines
            )
        } else {
            // Neither outline nor annotations: emit a clean starter skeleton linked to page 1.
            lines.append("- Source ([Page 1](\(encodedTarget)#page=1))")
            lines.append("- Key Takeaways")
            lines.append("- Questions")
        }

        return LeafspanPDFMindMapResult(
            title: cleanTitle,
            suggestedFilename: safeFilename,
            markdown: lines.joined(separator: "\n") + "\n",
            outlineNodeCount: outlineCount,
            annotationCount: activeAnnotations.count
        )
    }

    private static func appendFrontmatter(
        pdfLinkPath: String,
        options: LeafspanPDFMindMapProjectionOptions,
        into lines: inout [String]
    ) {
        lines.append("---")
        lines.append("type: mindmap")
        lines.append("source: \(yamlScalar(pdfLinkPath))")
        let cleanTags = options.tags
            .map(sanitizeSingleLine)
            .filter { !$0.isEmpty }
        if !cleanTags.isEmpty {
            let tagList = cleanTags.map(yamlScalar).joined(separator: ", ")
            lines.append("tags: [\(tagList)]")
        }
        lines.append("---")
        lines.append("")
    }

    private static func appendOutlineSection(
        outline: [LeafspanPDFOutlineItem],
        annotations: [LeafspanPDFStudyRecord],
        encodedTarget: String,
        maxQuoteLength: Int,
        into lines: inout [String]
    ) {
        // Assign each annotation to the deepest outline node whose page <= annotation.page.
        let flattened = flattenOutlineWithPaths(outline)
        var annotationsByNodePath: [[Int]: [LeafspanPDFStudyRecord]] = [:]
        var unassignedAnnotations: [LeafspanPDFStudyRecord] = []

        for record in annotations {
            if let targetPath = bestOutlinePath(forPage: record.page, in: flattened) {
                annotationsByNodePath[targetPath, default: []].append(record)
            } else {
                unassignedAnnotations.append(record)
            }
        }

        func emitOutline(_ items: [LeafspanPDFOutlineItem], depth: Int, parentPath: [Int]) {
            let indent = String(repeating: "  ", count: depth)
            for (index, item) in items.enumerated() {
                let currentPath = parentPath + [index]
                let escapedTitle = escapeInlineText(item.title)
                if let page = item.page, page > 0 {
                    lines.append("\(indent)- \(escapedTitle) ([p. \(page)](\(encodedTarget)#page=\(page)))")
                } else {
                    lines.append("\(indent)- \(escapedTitle)")
                }

                if let attached = annotationsByNodePath[currentPath], !attached.isEmpty {
                    for record in attached {
                        emitAnnotation(record, depth: depth + 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, into: &lines)
                    }
                }

                if !item.children.isEmpty {
                    emitOutline(item.children, depth: depth + 1, parentPath: currentPath)
                }
            }
        }

        emitOutline(outline, depth: 0, parentPath: [])

        if !unassignedAnnotations.isEmpty {
            lines.append("- Highlights & Notes")
            for record in unassignedAnnotations {
                emitAnnotation(record, depth: 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, into: &lines)
            }
        }
    }

    private static func appendPageGroupedAnnotations(
        _ annotations: [LeafspanPDFStudyRecord],
        encodedTarget: String,
        maxQuoteLength: Int,
        into lines: inout [String]
    ) {
        // No PDF outline: group valid-page annotations cleanly by page and isolate invalid pages.
        var pagesOrder: [Int] = []
        var byPage: [Int: [LeafspanPDFStudyRecord]] = [:]
        var unpagedAnnotations: [LeafspanPDFStudyRecord] = []
        for record in annotations {
            guard record.page > 0 else {
                unpagedAnnotations.append(record)
                continue
            }
            if byPage[record.page] == nil {
                pagesOrder.append(record.page)
            }
            byPage[record.page, default: []].append(record)
        }
        for page in pagesOrder {
            lines.append("- [Page \(page)](\(encodedTarget)#page=\(page))")
            for record in byPage[page] ?? [] {
                emitAnnotation(record, depth: 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, into: &lines)
            }
        }
        if !unpagedAnnotations.isEmpty {
            lines.append("- Highlights & Notes")
            for record in unpagedAnnotations {
                emitAnnotation(record, depth: 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, into: &lines)
            }
        }
    }

    // MARK: - Helpers

    private struct IndexedOutlineNode {
        let path: [Int]
        let page: Int
        let depth: Int
        let order: Int
    }

    private static func flattenOutlineWithPaths(_ items: [LeafspanPDFOutlineItem]) -> [IndexedOutlineNode] {
        var result: [IndexedOutlineNode] = []
        var order = 0

        func walk(_ list: [LeafspanPDFOutlineItem], parentPath: [Int], depth: Int) {
            for (idx, item) in list.enumerated() {
                let path = parentPath + [idx]
                if let page = item.page, page > 0 {
                    result.append(IndexedOutlineNode(path: path, page: page, depth: depth, order: order))
                    order += 1
                }
                if !item.children.isEmpty {
                    walk(item.children, parentPath: path, depth: depth + 1)
                }
            }
        }

        walk(items, parentPath: [], depth: 0)
        return result
    }

    /// Finds the last outline node in document order whose page <= `targetPage`.
    /// Because children follow their parent in preorder traversal, this naturally picks
    /// the deepest matching section when a child starts on or before `targetPage`.
    private static func bestOutlinePath(forPage targetPage: Int, in nodes: [IndexedOutlineNode]) -> [Int]? {
        var best: IndexedOutlineNode?
        for node in nodes where node.page <= targetPage {
            if let current = best {
                if node.page > current.page || (node.page == current.page && node.order > current.order) {
                    best = node
                }
            } else {
                best = node
            }
        }
        return best?.path
    }

    private static func emitAnnotation(
        _ record: LeafspanPDFStudyRecord,
        depth: Int,
        encodedTarget: String,
        maxQuoteLength: Int,
        into lines: inout [String]
    ) {
        let indent = String(repeating: "  ", count: depth)
        let quoteText = truncate(sanitizeSingleLine(record.quote), limit: maxQuoteLength)
        let noteText = sanitizeSingleLine(record.note)
        let fragment: String
        if let rawFragment = record.anchorFragment?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawFragment.isEmpty,
           !rawFragment.contains("#"),
           !rawFragment.contains(where: \.isWhitespace),
           let parsedAnchor = LeafspanPDFSourceAnchor.parse(fragment: rawFragment),
           parsedAnchor.page == record.page {
            fragment = rawFragment
        } else {
            fragment = "page=\(record.page)"
        }
        let linkSuffix = record.page > 0
            ? " ([p. \(record.page)](\(encodedTarget)#\(fragment)))"
            : ""

        if !quoteText.isEmpty {
            lines.append("\(indent)- \(escapeInlineText(quoteText))\(linkSuffix)")
            if !noteText.isEmpty {
                lines.append("\(indent)  > \(escapeInlineText(noteText))")
            }
        } else if !noteText.isEmpty {
            lines.append("\(indent)- \(escapeInlineText(noteText))\(linkSuffix)")
        } else {
            lines.append("\(indent)- Highlight\(linkSuffix)")
        }
    }

    private static func resolvePageNumber(for outline: PDFOutline, in document: PDFDocument) -> Int? {
        if let page = outline.destination?.page {
            let idx = document.index(for: page)
            return idx >= 0 && idx != NSNotFound ? idx + 1 : nil
        }
        if let goTo = outline.action as? PDFActionGoTo,
           let page = goTo.destination.page {
            let idx = document.index(for: page)
            return idx >= 0 && idx != NSNotFound ? idx + 1 : nil
        }
        return nil
    }

    private static func countNodes(in items: [LeafspanPDFOutlineItem]) -> Int {
        items.reduce(0) { $0 + 1 + countNodes(in: $1.children) }
    }

    private static func sanitizeSingleLine(_ text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        let effectiveLimit = max(1, limit)
        guard text.count > effectiveLimit else { return text }
        let idx = text.index(text.startIndex, offsetBy: max(1, effectiveLimit - 1))
        return String(text[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func sanitizedFilename(baseTitle: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = baseTitle
            .components(separatedBy: invalid)
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = cleaned.isEmpty ? "PDF" : cleaned
        return "\(stem) - Mind Map.md"
    }

    private static func encodeMarkdownLinkTarget(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "#?()%")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    private static func yamlScalar(_ value: String) -> String {
        let trimmed = sanitizeSingleLine(value)
        let specialCharacters = CharacterSet(charactersIn: ":,[]{}#\"'\\&*!|>%@` \t")
        let needsQuoting = trimmed.isEmpty
            || trimmed.hasPrefix("-")
            || trimmed.hasPrefix("?")
            || trimmed.rangeOfCharacter(from: specialCharacters) != nil
        guard needsQuoting else { return trimmed }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func escapeInlineText(_ text: String) -> String {
        let flattened = sanitizeSingleLine(text)
        let punctuation: Set<Character> = ["\\", "`", "*", "_", "[", "]", "<", ">"]
        var out = ""
        out.reserveCapacity(flattened.count)
        for ch in flattened {
            if punctuation.contains(ch) {
                out.append("\\")
            }
            out.append(ch)
        }
        return out
    }
}
