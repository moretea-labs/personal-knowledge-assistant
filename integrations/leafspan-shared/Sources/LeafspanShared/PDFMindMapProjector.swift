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

    public static let maxQuoteLengthPresets: [Int] = [80, 140, 240, 400]

    /// Parses comma-, Chinese-comma-, or newline-separated tags, stripping leading `#` and deduplicating case-insensitively.
    public static func parseTags(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，\n\r")
        var seen = Set<String>()
        var result: [String] = []
        for token in raw.components(separatedBy: separators) {
            var cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
            while cleaned.hasPrefix("#") {
                cleaned.removeFirst()
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !cleaned.isEmpty else { continue }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted {
                result.append(cleaned)
            }
        }
        return result
    }
}

/// Sendable snapshot of outline and embedded annotations extracted from a `PDFDocument`
/// so callers never pass non-Sendable `PDFDocument` instances across concurrency boundaries.
public struct LeafspanPDFMindMapInputs: Equatable, Sendable {
    public let title: String
    public let pdfKey: String
    public let outline: [LeafspanPDFOutlineItem]
    public let embeddedAnnotations: [LeafspanPDFStudyRecord]

    public init(
        title: String,
        pdfKey: String,
        outline: [LeafspanPDFOutlineItem],
        embeddedAnnotations: [LeafspanPDFStudyRecord]
    ) {
        self.title = title
        self.pdfKey = pdfKey
        self.outline = outline
        self.embeddedAnnotations = embeddedAnnotations
    }
}

/// Result of incrementally merging newly added PDF annotations into an existing Mind Map.
public struct LeafspanPDFMindMapSyncResult: Equatable, Sendable {
    public let markdown: String
    public let addedCount: Int

    public init(markdown: String, addedCount: Int) {
        self.markdown = markdown
        self.addedCount = addedCount
    }
}

/// Errors raised when incrementally syncing PDF annotations to an on-disk Markdown Mind Map.
public enum LeafspanPDFMindMapSyncError: Error, Equatable, Sendable {
    case nonMarkdownTarget
    case symbolicLinkNotAllowed
    case cloudPlaceholderNotDownloaded
    case missingTargetFile
    case unreadableTargetFile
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

    /// Extracts Sendable outline and embedded annotation inputs from a live `PDFDocument`
    /// on its owning thread/actor before any background projection or file I/O.
    public static func extractProjectionInputs(
        from document: PDFDocument,
        pdfURL: URL,
        workspaceRoot: URL?,
        options: LeafspanPDFMindMapProjectionOptions = .init()
    ) -> LeafspanPDFMindMapInputs {
        let title = pdfURL.deletingPathExtension().lastPathComponent
        let pdfKey = LeafspanPDFAnnotationInterop.pdfKey(for: pdfURL, in: workspaceRoot)
        let outline = options.includeOutline ? extractOutline(from: document) : []
        let embedded = options.includeAnnotations
            ? LeafspanPDFAnnotationInterop.extractEmbeddedRecords(
                from: document,
                pdfKey: pdfKey,
                excluding: []
            )
            : []
        return LeafspanPDFMindMapInputs(
            title: title,
            pdfKey: pdfKey,
            outline: outline,
            embeddedAnnotations: embedded
        )
    }

    /// Computes a stable relative Markdown link path from `outputDirectory` (defaulting to the
    /// PDF's parent directory) to `pdfURL`, avoiding broken links when Mind Maps live in subfolders.
    public static func relativePDFLinkPath(
        for pdfURL: URL,
        relativeTo outputDirectory: URL? = nil,
        workspaceRoot: URL? = nil
    ) -> String {
        let baseDir = (outputDirectory ?? pdfURL.deletingLastPathComponent())
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let canonicalPDF = pdfURL
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL

        if baseDir == canonicalPDF.deletingLastPathComponent() {
            return pdfURL.lastPathComponent
        }

        if let workspaceRoot {
            let canonicalRoot = workspaceRoot
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .standardizedFileURL
            let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
            let baseInRoot = baseDir.path == canonicalRoot.path || baseDir.path.hasPrefix(rootPrefix)
            let pdfInRoot = canonicalPDF.path.hasPrefix(rootPrefix)
            if baseInRoot != pdfInRoot {
                return pdfURL.lastPathComponent
            }
        }

        let baseParts = baseDir.pathComponents
        let targetParts = canonicalPDF.pathComponents
        var common = 0
        while common < min(baseParts.count, targetParts.count), baseParts[common] == targetParts[common] {
            common += 1
        }
        guard common > 1 else {
            return pdfURL.lastPathComponent
        }
        let up = Array(repeating: "..", count: baseParts.count - common)
        let down = Array(targetParts[common...])
        let joined = (up + down).joined(separator: "/")
        return joined.isEmpty ? pdfURL.lastPathComponent : joined
    }

    /// Returns a sanitized, localized Mind Map filename matching cross-platform conventions.
    public static func suggestedFilename(
        baseTitle: String,
        language: LeafspanStudyLanguage = .english
    ) -> String {
        sanitizedFilename(baseTitle: baseTitle, language: language)
    }

    /// Projects a live `PDFDocument` together with sidecar and embedded PDFKit annotations.
    public static func project(
        document: PDFDocument,
        pdfURL: URL,
        workspaceRoot: URL?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        outputDirectory: URL? = nil,
        language: LeafspanStudyLanguage = .english
    ) -> LeafspanPDFMindMapResult {
        let inputs = extractProjectionInputs(
            from: document,
            pdfURL: pdfURL,
            workspaceRoot: workspaceRoot,
            options: options
        )
        return project(
            inputs: inputs,
            pdfURL: pdfURL,
            workspaceRoot: workspaceRoot,
            sidecarRecords: sidecarRecords,
            options: options,
            outputDirectory: outputDirectory,
            language: language
        )
    }

    /// Projects pre-extracted Sendable PDF inputs together with sidecar annotations.
    public static func project(
        inputs: LeafspanPDFMindMapInputs,
        pdfURL: URL,
        workspaceRoot: URL?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        outputDirectory: URL? = nil,
        language: LeafspanStudyLanguage = .english
    ) -> LeafspanPDFMindMapResult {
        let pdfLinkPath = relativePDFLinkPath(
            for: pdfURL,
            relativeTo: outputDirectory,
            workspaceRoot: workspaceRoot
        )

        var allAnnotations: [LeafspanPDFStudyRecord] = []
        if options.includeAnnotations {
            let sidecar = sidecarRecords ?? LeafspanPDFAnnotationInterop.loadSidecarRecords(
                for: pdfURL,
                in: workspaceRoot
            )
            let embedded = filterEmbedded(inputs.embeddedAnnotations, excluding: sidecar)
            allAnnotations = (sidecar + embedded).sorted { lhs, rhs in
                if lhs.page != rhs.page { return lhs.page < rhs.page }
                return lhs.createdAt < rhs.createdAt
            }
        }

        return project(
            title: inputs.title,
            pdfLinkPath: pdfLinkPath,
            outline: inputs.outline,
            annotations: allAnnotations,
            options: options,
            language: language
        )
    }

    /// Pure deterministic projection from outline items and study annotations into Leafspan's
    /// canonical Markdown Mind Map outline (`# Root` + nested `- Branch` + `> Note` blockquotes).
    public static func project(
        title: String,
        pdfLinkPath: String,
        outline: [LeafspanPDFOutlineItem],
        annotations: [LeafspanPDFStudyRecord],
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english
    ) -> LeafspanPDFMindMapResult {
        let cleanTitle = sanitizeSingleLine(title).isEmpty ? "PDF Mind Map" : sanitizeSingleLine(title)
        let safeFilename = sanitizedFilename(baseTitle: cleanTitle, language: language)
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
                language: language,
                into: &lines
            )
        } else if !activeAnnotations.isEmpty {
            appendPageGroupedAnnotations(
                activeAnnotations,
                encodedTarget: encodedTarget,
                maxQuoteLength: options.maxQuoteLength,
                language: language,
                into: &lines
            )
        } else {
            // Neither outline nor annotations: emit a clean starter skeleton linked to page 1.
            appendStarterSkeleton(encodedTarget: encodedTarget, language: language, into: &lines)
        }

        return LeafspanPDFMindMapResult(
            title: cleanTitle,
            suggestedFilename: safeFilename,
            markdown: lines.joined(separator: "\n") + "\n",
            outlineNodeCount: outlineCount,
            annotationCount: activeAnnotations.count
        )
    }

    /// Returns true only when `url` refers to a Markdown note (`.md` or `.markdown`).
    public static func isEligibleMarkdownMindMapTarget(_ url: URL?) -> Bool {
        guard let url else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "md" || ext == "markdown"
    }

    /// Safely reads an existing on-disk Markdown Mind Map, merges incremental PDF annotations,
    /// and writes atomically only when new annotations are added. Rejects non-Markdown files,
    /// symlinks, cloud-evicted placeholders, and unreadable targets without overwriting disk state.
    public static func syncAnnotationsToFile(
        mindMapURL: URL,
        pdfURL: URL,
        workspaceRoot: URL?,
        annotations: [LeafspanPDFStudyRecord],
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english,
        fileManager: FileManager = .default,
        isEvicted: ((URL) -> Bool)? = nil
    ) throws -> LeafspanPDFMindMapSyncResult {
        let targetURL = mindMapURL.standardizedFileURL
        guard isEligibleMarkdownMindMapTarget(targetURL) else {
            throw LeafspanPDFMindMapSyncError.nonMarkdownTarget
        }
        guard !LeafspanPathSecurity.isSymbolicLink(at: targetURL, fileManager: fileManager) else {
            throw LeafspanPDFMindMapSyncError.symbolicLinkNotAllowed
        }
        let evictedCheck = isEvicted ?? { candidate in
            LeafspanCloudFileInspector.hasEvictedPlaceholder(at: candidate, fileManager: fileManager)
                || LeafspanCloudFileInspector.isDataless(candidate)
        }
        if evictedCheck(targetURL) {
            throw LeafspanPDFMindMapSyncError.cloudPlaceholderNotDownloaded
        }
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw LeafspanPDFMindMapSyncError.missingTargetFile
        }
        let data = try LeafspanCoordinatedFileIO.coordinatedRead(from: targetURL, fileManager: fileManager)
        guard let existing = String(data: data, encoding: .utf8) else {
            throw LeafspanPDFMindMapSyncError.unreadableTargetFile
        }
        let linkPath = relativePDFLinkPath(
            for: pdfURL,
            relativeTo: targetURL.deletingLastPathComponent(),
            workspaceRoot: workspaceRoot
        )
        let syncResult = mergeIncrementalAnnotations(
            existingMarkdown: existing,
            pdfLinkPath: linkPath,
            annotations: annotations,
            options: options,
            language: language
        )
        if syncResult.addedCount > 0 {
            _ = try LeafspanSafeFileWriter.writeTextAtomically(
                syncResult.markdown,
                to: targetURL,
                expectedModifiedAt: nil
            )
        }
        return syncResult
    }

    /// Incrementally appends newly added annotations into an existing Mind Map Markdown file
    /// without duplicating existing highlights/anchors or overwriting user-edited outline nodes.
    public static func mergeIncrementalAnnotations(
        existingMarkdown: String,
        pdfLinkPath: String,
        annotations: [LeafspanPDFStudyRecord],
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english
    ) -> LeafspanPDFMindMapSyncResult {
        guard options.includeAnnotations, !annotations.isEmpty else {
            return LeafspanPDFMindMapSyncResult(markdown: existingMarkdown, addedCount: 0)
        }
        let encodedTarget = encodeMarkdownLinkTarget(pdfLinkPath)
        let sorted = annotations.sorted { lhs, rhs in
            if lhs.page != rhs.page { return lhs.page < rhs.page }
            return lhs.createdAt < rhs.createdAt
        }
        let existingFragments = extractExistingFragments(in: existingMarkdown)
        let normalizedExistingLines = Set(
            existingMarkdown
                .replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
        )

        var newRecords: [LeafspanPDFStudyRecord] = []
        for record in sorted {
            let fragment = resolvedFragment(for: record)
            if fragment != "page=\(record.page)", existingFragments.contains(fragment) {
                continue
            }
            var probe: [String] = []
            emitAnnotation(
                record,
                depth: 1,
                encodedTarget: encodedTarget,
                maxQuoteLength: options.maxQuoteLength,
                language: language,
                into: &probe
            )
            let primaryLine = probe.first?.trimmingCharacters(in: .whitespaces) ?? ""
            if !primaryLine.isEmpty && normalizedExistingLines.contains(primaryLine) {
                continue
            }
            newRecords.append(record)
        }

        guard !newRecords.isEmpty else {
            return LeafspanPDFMindMapSyncResult(markdown: existingMarkdown, addedCount: 0)
        }

        var lines = existingMarkdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        while lines.last?.isEmpty == true {
            lines.removeLast()
        }
        let knownHeadings = Set(LeafspanStudyLanguage.allCases.map { "- \(highlightsHeading(language: $0))" })
        let lastTopLevelBullet = lines.last(where: { $0.hasPrefix("- ") })?.trimmingCharacters(in: .whitespaces)
        if lastTopLevelBullet.map(knownHeadings.contains) != true {
            lines.append("- \(highlightsHeading(language: language))")
        }
        for record in newRecords {
            emitAnnotation(
                record,
                depth: 1,
                encodedTarget: encodedTarget,
                maxQuoteLength: options.maxQuoteLength,
                language: language,
                into: &lines
            )
        }
        return LeafspanPDFMindMapSyncResult(
            markdown: lines.joined(separator: "\n") + "\n",
            addedCount: newRecords.count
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
        language: LeafspanStudyLanguage,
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
                    lines.append("\(indent)- \(escapedTitle) ([\(pageAnchorLabel(page: page, language: language))](\(encodedTarget)#page=\(page)))")
                } else {
                    lines.append("\(indent)- \(escapedTitle)")
                }

                if let attached = annotationsByNodePath[currentPath], !attached.isEmpty {
                    for record in attached {
                        emitAnnotation(record, depth: depth + 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, language: language, into: &lines)
                    }
                }

                if !item.children.isEmpty {
                    emitOutline(item.children, depth: depth + 1, parentPath: currentPath)
                }
            }
        }

        emitOutline(outline, depth: 0, parentPath: [])

        if !unassignedAnnotations.isEmpty {
            lines.append("- \(highlightsHeading(language: language))")
            for record in unassignedAnnotations {
                emitAnnotation(record, depth: 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, language: language, into: &lines)
            }
        }
    }

    private static func appendPageGroupedAnnotations(
        _ annotations: [LeafspanPDFStudyRecord],
        encodedTarget: String,
        maxQuoteLength: Int,
        language: LeafspanStudyLanguage,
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
            lines.append("- [\(pageSectionLabel(page: page, language: language))](\(encodedTarget)#page=\(page))")
            for record in byPage[page] ?? [] {
                emitAnnotation(record, depth: 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, language: language, into: &lines)
            }
        }
        if !unpagedAnnotations.isEmpty {
            lines.append("- \(highlightsHeading(language: language))")
            for record in unpagedAnnotations {
                emitAnnotation(record, depth: 1, encodedTarget: encodedTarget, maxQuoteLength: maxQuoteLength, language: language, into: &lines)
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
        language: LeafspanStudyLanguage,
        into lines: inout [String]
    ) {
        let indent = String(repeating: "  ", count: depth)
        let quoteText = truncate(sanitizeSingleLine(record.quote), limit: maxQuoteLength)
        let noteText = sanitizeSingleLine(record.note)
        let fragment = resolvedFragment(for: record)
        let linkSuffix = record.page > 0
            ? " ([\(pageAnchorLabel(page: record.page, language: language))](\(encodedTarget)#\(fragment)))"
            : ""

        if !quoteText.isEmpty {
            lines.append("\(indent)- \(escapeInlineText(quoteText))\(linkSuffix)")
            if !noteText.isEmpty {
                lines.append("\(indent)  > \(escapeInlineText(noteText))")
            }
        } else if !noteText.isEmpty {
            lines.append("\(indent)- \(escapeInlineText(noteText))\(linkSuffix)")
        } else {
            lines.append("\(indent)- \(bareHighlightLabel(language: language))\(linkSuffix)")
        }
    }

    private static func resolvedFragment(for record: LeafspanPDFStudyRecord) -> String {
        if let rawFragment = record.anchorFragment?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawFragment.isEmpty,
           !rawFragment.contains("#"),
           !rawFragment.contains(where: \.isWhitespace),
           let parsedAnchor = LeafspanPDFSourceAnchor.parse(fragment: rawFragment),
           parsedAnchor.page == record.page {
            return rawFragment
        }
        return "page=\(record.page)"
    }

    private static func filterEmbedded(
        _ embedded: [LeafspanPDFStudyRecord],
        excluding sidecar: [LeafspanPDFStudyRecord]
    ) -> [LeafspanPDFStudyRecord] {
        guard !sidecar.isEmpty else { return embedded }
        let sidecarFragments = Set(sidecar.compactMap(\.anchorFragment))
        let sidecarSignatures = Set(
            sidecar.map { "\($0.page)|\($0.quote.trimmingCharacters(in: .whitespacesAndNewlines))" }
        )
        return embedded.filter { record in
            if let fragment = record.anchorFragment, sidecarFragments.contains(fragment) {
                return false
            }
            let sig = "\(record.page)|\(record.quote.trimmingCharacters(in: .whitespacesAndNewlines))"
            return !sidecarSignatures.contains(sig)
        }
    }

    private static func extractExistingFragments(in markdown: String) -> Set<String> {
        var result: Set<String> = []
        let pattern = ##"\#([A-Za-z0-9_=&.%+-]+)\)"##
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        for match in matches where match.numberOfRanges > 1 {
            result.insert(ns.substring(with: match.range(at: 1)))
        }
        return result
    }

    private static func appendStarterSkeleton(
        encodedTarget: String,
        language: LeafspanStudyLanguage,
        into lines: inout [String]
    ) {
        switch language {
        case .english:
            lines.append("- Source ([Page 1](\(encodedTarget)#page=1))")
            lines.append("- Key Takeaways")
            lines.append("- Questions")
        case .simplifiedChinese:
            lines.append("- 来源（[第 1 页](\(encodedTarget)#page=1)）")
            lines.append("- 核心要点")
            lines.append("- 待思考问题")
        case .japanese:
            lines.append("- 出典（[1 ページ](\(encodedTarget)#page=1)）")
            lines.append("- 重要なポイント")
            lines.append("- 疑問・論点")
        }
    }

    private static func highlightsHeading(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Highlights & Notes"
        case .simplifiedChinese: return "高亮与批注"
        case .japanese: return "ハイライトとメモ"
        }
    }

    private static func pageSectionLabel(page: Int, language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Page \(page)"
        case .simplifiedChinese: return "第 \(page) 页"
        case .japanese: return "\(page) ページ"
        }
    }

    private static func pageAnchorLabel(page: Int, language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "p. \(page)"
        case .simplifiedChinese: return "第 \(page) 页"
        case .japanese: return "p. \(page)"
        }
    }

    private static func bareHighlightLabel(language: LeafspanStudyLanguage) -> String {
        switch language {
        case .english: return "Highlight"
        case .simplifiedChinese: return "高亮"
        case .japanese: return "ハイライト"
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

    private static func sanitizedFilename(
        baseTitle: String,
        language: LeafspanStudyLanguage = .english
    ) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = baseTitle
            .components(separatedBy: invalid)
            .joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = cleaned.isEmpty ? "PDF" : cleaned
        switch language {
        case .english:
            return "\(stem) - Mind Map.md"
        case .simplifiedChinese:
            return "\(stem) 思维导图.md"
        case .japanese:
            return "\(stem) マインドマップ.md"
        }
    }

    private static func encodeMarkdownLinkTarget(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "#?()%")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    private static let yamlReservedLiterals: Set<String> = [
        "true", "false", "yes", "no", "on", "off", "null", "~"
    ]

    private static func yamlScalar(_ value: String) -> String {
        let trimmed = sanitizeSingleLine(value)
        let specialCharacters = CharacterSet(charactersIn: ":,[]{}#\"'\\&*!|>%@` \t")
        let isReservedOrNumeric = yamlReservedLiterals.contains(trimmed.lowercased())
            || Double(trimmed) != nil
        let needsQuoting = trimmed.isEmpty
            || isReservedOrNumeric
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
