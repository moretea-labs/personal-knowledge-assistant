import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit

actor IPadPDFWriteCoordinator {
    static let shared = IPadPDFWriteCoordinator()

    func write(_ doc: PDFDocument, to targetURL: URL) -> Bool {
        guard !doc.isLocked else { return false }
        return writeTempFile(to: targetURL) { tempURL in
            doc.write(to: tempURL)
        }
    }

    func writeData(_ data: Data, to targetURL: URL) -> Bool {
        writeTempFile(to: targetURL) { tempURL in
            do {
                try data.write(to: tempURL, options: .atomic)
                return true
            } catch {
                return false
            }
        }
    }

    private func writeTempFile(to targetURL: URL, populate: (URL) -> Bool) -> Bool {
        let fm = FileManager.default
        let dir = targetURL.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        guard populate(tempURL) else {
            return false
        }

        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }

        var coordinationError: NSError?
        var replaced = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                _ = try fm.replaceItemAt(coordinatedURL, withItemAt: tempURL)
                replaced = true
            } catch {
                replaced = false
            }
        }
        if replaced && coordinationError == nil {
            return true
        }
        guard fm.fileExists(atPath: targetURL.path) else {
            return false
        }
        if (try? fm.replaceItemAt(targetURL, withItemAt: tempURL)) != nil {
            return true
        }
        return false
    }
}

final class IPadPDFDocumentMemoryCache: @unchecked Sendable {
    static let shared = IPadPDFDocumentMemoryCache()

    private let cache: NSCache<NSString, PDFDocument> = {
        let c = NSCache<NSString, PDFDocument>()
        c.countLimit = 4
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var keysByPath: [String: Set<NSString>] = [:]
    private var generationByPath: [String: UInt64] = [:]
    private var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictAll()
        }
    }

    func evictAll() {
        cache.removeAllObjects()
        lock.lock()
        keysByPath.removeAll()
        lock.unlock()
    }

    private func cacheEntryInfo(for path: String) -> (key: NSString, fileSize: Int?) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let modDate = attrs?[.modificationDate] as? Date
        let mtimeMs = Int64(((modDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        let rawSize = (attrs?[.size] as? NSNumber)?.intValue
        let fileSize = rawSize ?? 0
        lock.lock()
        let generation = generationByPath[path] ?? 0
        lock.unlock()
        return ("\(path)#\(mtimeMs)#\(fileSize)#g\(generation)" as NSString, rawSize)
    }

    func cachedDocument(for url: URL) -> PDFDocument? {
        let path = url.standardizedFileURL.path
        let info = cacheEntryInfo(for: path)
        return cache.object(forKey: info.key)
    }

    func load(url: URL) -> PDFDocument? {
        let path = url.standardizedFileURL.path
        let info = cacheEntryInfo(for: path)
        if let cached = cache.object(forKey: info.key) {
            return cached
        }
        guard let loaded = IPadCoordinatedFileReader.loadPDF(from: url), loaded.pageCount > 0 else {
            return nil
        }
        let estimatedCost = max(1, info.fileSize ?? (loaded.pageCount * 64 * 1024))
        cache.setObject(loaded, forKey: info.key, cost: estimatedCost)
        lock.lock()
        keysByPath[path, default: []].insert(info.key)
        lock.unlock()
        return loaded
    }

    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.lock()
        generationByPath[path, default: 0] &+= 1
        let keys = keysByPath.removeValue(forKey: path) ?? []
        lock.unlock()
        for key in keys {
            cache.removeObject(forKey: key)
        }
    }

    func invalidateSubtree(url: URL) {
        let stdURL = url.standardizedFileURL
        let stdPath = stdURL.path
        let canonicalPath = stdURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidates = Set([stdPath, canonicalPath])
        let prefixes = candidates.map { $0 == "/" ? "/" : ($0.hasSuffix("/") ? $0 : $0 + "/") }

        lock.lock()
        for candidate in candidates {
            generationByPath[candidate, default: 0] &+= 1
        }
        let matchingPaths = Set(keysByPath.keys).union(generationByPath.keys).filter { path in
            candidates.contains(path) || prefixes.contains(where: { path.hasPrefix($0) })
        }
        var keysToRemove: [NSString] = []
        for path in matchingPaths {
            generationByPath[path, default: 0] &+= 1
            if let keys = keysByPath.removeValue(forKey: path) {
                keysToRemove.append(contentsOf: keys)
            }
        }
        lock.unlock()

        for key in keysToRemove {
            cache.removeObject(forKey: key)
        }
    }
}

enum IPadPDFInkTool: Hashable {
    case pen
    case marker
    case eraser
}

struct IPadPDFNoteDraft: Identifiable {
    let id = UUID()
    let page: PDFPage
    let existingAnnotation: PDFAnnotation?
    let excerpt: String?
}

struct IPadPDFHighlightRequest: Equatable {
    enum Action {
        case add(color: UIColor, subtype: PDFAnnotationSubtype)
        case removeInSelection
        case clearSelection
    }

    let id = UUID()
    let action: Action

    static func add(color: UIColor, subtype: PDFAnnotationSubtype) -> IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .add(color: color, subtype: subtype))
    }

    static var removeInSelection: IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .removeInSelection)
    }

    static var clearSelection: IPadPDFHighlightRequest {
        IPadPDFHighlightRequest(action: .clearSelection)
    }

    static func == (lhs: IPadPDFHighlightRequest, rhs: IPadPDFHighlightRequest) -> Bool {
        lhs.id == rhs.id
    }
}

struct IPadSelectedPDFAnnotation: Identifiable {
    let id = UUID()
    let page: PDFPage
    let annotation: PDFAnnotation
    let excerpt: String
}

enum IPadPDFAnnotationUndoEntry {
    case added([(PDFPage, PDFAnnotation)])
    case removed([(PDFPage, PDFAnnotation)])
    case colorChanged(page: PDFPage, annotation: PDFAnnotation, oldColor: UIColor, newColor: UIColor)
    case borderWidthChanged(page: PDFPage, annotation: PDFAnnotation, oldWidth: CGFloat, newWidth: CGFloat)
    case contentsChanged(page: PDFPage, annotation: PDFAnnotation, oldContents: String?, newContents: String?)
}

struct IPadPDFOutlineItem: Identifiable {
    let id: String
    let title: String
    let level: Int
    let pageNumber: Int

    static func extract(from document: PDFDocument) -> [IPadPDFOutlineItem] {
        guard !document.isLocked, let root = document.outlineRoot else { return [] }
        var items: [IPadPDFOutlineItem] = []
        func visit(_ outline: PDFOutline, level: Int) {
            for idx in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: idx) else { continue }
                if let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !label.isEmpty,
                   let page = child.destination?.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound {
                        items.append(IPadPDFOutlineItem(
                            id: "\(items.count)-\(pageIndex)",
                            title: label,
                            level: level,
                            pageNumber: pageIndex + 1
                        ))
                    }
                }
                if child.numberOfChildren > 0 && items.count < 300 {
                    visit(child, level: level + 1)
                }
            }
        }
        visit(root, level: 0)
        return items
    }
}

struct IPadPDFSearchHit: Identifiable {
    let id: String
    let pageNumber: Int
    let excerpt: String
    let selection: PDFSelection
}

struct IPadPDFHighlightItem: Identifiable {
    let id: String
    let pageNumber: Int
    let excerpt: String
    let noteContents: String?
    let typeSymbolName: String
    let color: UIColor
    let page: PDFPage
    let annotation: PDFAnnotation

    static func extract(from document: PDFDocument) -> [IPadPDFHighlightItem] {
        guard !document.isLocked else { return [] }
        var items: [IPadPDFHighlightItem] = []
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            for (aIdx, ann) in page.annotations.enumerated() {
                if IPadPDFDocumentHelpers.isTransientOverlayAnnotation(ann) { continue }
                guard ann.type == "Highlight" || ann.type == "Underline" || ann.type == "StrikeOut" || ann.type == "Text" else { continue }
                let noteText = ann.contents?.trimmingCharacters(in: .whitespacesAndNewlines)
                let symbol: String
                switch ann.type {
                case "Underline": symbol = "underline"
                case "StrikeOut": symbol = "strikethrough"
                case "Text": symbol = "note.text"
                default: symbol = "highlighter"
                }
                let excerpt: String
                if ann.type == "Text" {
                    excerpt = (noteText?.isEmpty == false) ? noteText! : String(localized: "Note")
                } else {
                    let rawText = IPadPDFDocumentHelpers.normalizedSingleLineExcerpt(
                        page.selection(for: ann.bounds)?.string
                    )
                    excerpt = rawText.isEmpty ? String(localized: "Highlighted passage") : rawText
                }
                items.append(IPadPDFHighlightItem(
                    id: "\(idx)-\(aIdx)-\(ObjectIdentifier(ann).hashValue)",
                    pageNumber: idx + 1,
                    excerpt: excerpt,
                    noteContents: ann.type == "Text" ? nil : noteText,
                    typeSymbolName: symbol,
                    color: ann.color,
                    page: page,
                    annotation: ann
                ))
            }
        }
        return items
    }
}

extension Notification.Name {
    static let leafspanPDFInkFlushRequested = Notification.Name("LeafspanPDFInkFlushRequested")
}

/// PDF ink annotation that renders a variable-width tapered ribbon path derived
/// from Apple Pencil `PKStrokePoint` pressure/size samples in-app while retaining
/// a standard `/Ink` centerline path for external PDF viewers and eraser hit-testing.
final class IPadPressureInkAnnotation: PDFAnnotation {
    var localRibbonPath: CGPath?

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let ribbon = localRibbonPath else {
            super.draw(with: box, in: context)
            return
        }
        context.saveGState()
        context.translateBy(x: bounds.origin.x, y: bounds.origin.y)
        context.setFillColor(color.cgColor)
        context.addPath(ribbon)
        context.fillPath(using: .winding)
        context.restoreGState()
    }
}

enum IPadPDFInkStrokeProcessor {
    struct PageSample: Equatable {
        let pageIndex: Int
        let point: CGPoint
        let width: CGFloat
    }

    static func effectiveWidth(
        size: CGSize,
        force: CGFloat,
        fallbackLineWidth: CGFloat,
        scaleFactor: CGFloat,
        isMarker: Bool
    ) -> CGFloat {
        let safeScale = max(scaleFactor, 0.25)
        let baseSizeWidth = max(size.width, size.height)
        let rawCanvasWidth: CGFloat
        if baseSizeWidth.isFinite && baseSizeWidth > 0.1 {
            rawCanvasWidth = baseSizeWidth
        } else {
            rawCanvasWidth = fallbackLineWidth
        }
        let pressureMultiplier: CGFloat
        if !isMarker && force.isFinite && force > 0 {
            pressureMultiplier = min(max(0.55 + force * 0.45, 0.55), 1.65)
        } else {
            pressureMultiplier = 1.0
        }
        let pageWidth = (rawCanvasWidth * pressureMultiplier) / safeScale
        let minWidth: CGFloat = isMarker ? 2.0 : 0.45
        let maxWidth: CGFloat = isMarker ? 64.0 : 28.0
        return min(max(pageWidth, minWidth), maxWidth)
    }

    static func splitSamplesByPage(_ samples: [PageSample]) -> [(pageIndex: Int, samples: [PageSample])] {
        guard !samples.isEmpty else { return [] }
        var groups: [(pageIndex: Int, samples: [PageSample])] = []
        var currentPageIndex = samples[0].pageIndex
        var currentGroup: [PageSample] = [samples[0]]

        for sample in samples.dropFirst() {
            if sample.pageIndex == currentPageIndex {
                currentGroup.append(sample)
            } else {
                groups.append((pageIndex: currentPageIndex, samples: currentGroup))
                currentPageIndex = sample.pageIndex
                currentGroup = [sample]
            }
        }
        groups.append((pageIndex: currentPageIndex, samples: currentGroup))
        return groups
    }

    static func makeCenterlineBezierPath(from localPoints: [CGPoint]) -> UIBezierPath {
        let bezier = UIBezierPath()
        guard let first = localPoints.first else { return bezier }
        bezier.move(to: first)
        if localPoints.count == 2 {
            bezier.addLine(to: localPoints[1])
        } else if localPoints.count > 2 {
            for i in 1..<(localPoints.count - 1) {
                let midPt = CGPoint(
                    x: (localPoints[i].x + localPoints[i + 1].x) / 2,
                    y: (localPoints[i].y + localPoints[i + 1].y) / 2
                )
                bezier.addQuadCurve(to: midPt, controlPoint: localPoints[i])
            }
            if let last = localPoints.last {
                bezier.addLine(to: last)
            }
        }
        return bezier
    }

    static func makeVariableWidthRibbonPath(
        from localSamples: [(point: CGPoint, width: CGFloat)]
    ) -> CGPath? {
        guard let first = localSamples.first else { return nil }
        if localSamples.count == 1 {
            let r = max(0.35, first.width * 0.5)
            return CGPath(
                ellipseIn: CGRect(x: first.point.x - r, y: first.point.y - r, width: r * 2, height: r * 2),
                transform: nil
            )
        }

        // Deduplicate near-identical consecutive points to avoid zero-length normals.
        var pts: [(point: CGPoint, width: CGFloat)] = [first]
        for sample in localSamples.dropFirst() {
            let prev = pts[pts.count - 1].point
            if hypot(sample.point.x - prev.x, sample.point.y - prev.y) >= 0.15 {
                pts.append(sample)
            }
        }
        if pts.count == 1 {
            let r = max(0.35, pts[0].width * 0.5)
            return CGPath(
                ellipseIn: CGRect(x: pts[0].point.x - r, y: pts[0].point.y - r, width: r * 2, height: r * 2),
                transform: nil
            )
        }

        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        leftEdge.reserveCapacity(pts.count)
        rightEdge.reserveCapacity(pts.count)

        for i in 0..<pts.count {
            let prev = pts[max(0, i - 1)].point
            let next = pts[min(pts.count - 1, i + 1)].point
            let dx = next.x - prev.x
            let dy = next.y - prev.y
            let len = hypot(dx, dy)
            let nx: CGFloat
            let ny: CGFloat
            if len > 0.0001 {
                nx = -dy / len
                ny = dx / len
            } else {
                nx = 0
                ny = 1
            }
            let half = max(0.25, pts[i].width * 0.5)
            leftEdge.append(CGPoint(x: pts[i].point.x + nx * half, y: pts[i].point.y + ny * half))
            rightEdge.append(CGPoint(x: pts[i].point.x - nx * half, y: pts[i].point.y - ny * half))
        }

        let path = CGMutablePath()
        // Rounded start cap
        let startPt = pts[0].point
        let startR = max(0.25, pts[0].width * 0.5)
        let startAngle = atan2(leftEdge[0].y - startPt.y, leftEdge[0].x - startPt.x)
        path.addArc(center: startPt, radius: startR, startAngle: startAngle + .pi, endAngle: startAngle, clockwise: true)

        for i in 1..<leftEdge.count {
            path.addLine(to: leftEdge[i])
        }

        // Rounded end cap
        let endIdx = pts.count - 1
        let endPt = pts[endIdx].point
        let endR = max(0.25, pts[endIdx].width * 0.5)
        let endAngle = atan2(leftEdge[endIdx].y - endPt.y, leftEdge[endIdx].x - endPt.x)
        path.addArc(center: endPt, radius: endR, startAngle: endAngle, endAngle: endAngle - .pi, clockwise: true)

        for i in stride(from: rightEdge.count - 2, through: 0, by: -1) {
            path.addLine(to: rightEdge[i])
        }
        path.closeSubpath()
        return path
    }
}

final class IPadPDFInkCanvasView: PKCanvasView {
    var pencilOnlyMode = false

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if pencilOnlyMode,
           let touches = event?.allTouches,
           !touches.isEmpty,
           touches.allSatisfy({ $0.type != .pencil }) {
            return nil
        }
        return super.hitTest(point, with: event)
    }
}

enum IPadPDFDocumentHelpers {
    static func persistAndInvalidate(_ doc: PDFDocument, to targetURL: URL) async -> Bool {
        if await persistPDFDocument(doc, to: targetURL) {
            IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL)
            return true
        }
        return false
    }
    static func activeInkColor(index: Int) -> UIColor {
        let palette: [UIColor] = [
            UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 1.0),
            UIColor.systemBlue,
            UIColor.systemRed,
            UIColor.systemOrange
        ]
        return palette[min(max(0, index), palette.count - 1)]
    }

    static func preferredMarkupPreset(
        typeKey: String,
        colorKey: String
    ) -> (color: UIColor, subtype: PDFAnnotationSubtype) {
        let subtype: PDFAnnotationSubtype = switch typeKey {
        case "underline": .underline
        case "strikeOut": .strikeOut
        default: .highlight
        }
        if subtype == .underline {
            return (UIColor.systemBlue.withAlphaComponent(0.85), .underline)
        }
        if subtype == .strikeOut {
            return (UIColor.systemRed.withAlphaComponent(0.82), .strikeOut)
        }
        let color: UIColor = switch colorKey {
        case "green": UIColor.systemGreen.withAlphaComponent(0.38)
        case "blue": UIColor.systemBlue.withAlphaComponent(0.32)
        case "pink": UIColor.systemPink.withAlphaComponent(0.36)
        default: UIColor.systemYellow.withAlphaComponent(0.45)
        }
        return (color, .highlight)
    }

    static func resolveWorkspaceLink(_ link: URL, root: URL, relativeTo sourceURL: URL? = nil) -> URL? {
        let rawPath = link.path.removingPercentEncoding ?? link.path
        let isRootRelative = rawPath.hasPrefix("/")
        let relativePath = isRootRelative
            ? String(rawPath.dropFirst())
            : rawPath
        guard !relativePath.isEmpty else { return nil }

        let canonicalRoot = root.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let rootPrefix = canonicalRoot.path.hasSuffix("/")
            ? canonicalRoot.path
            : canonicalRoot.path + "/"

        if !isRootRelative, let sourceURL {
            let sourceBase = sourceURL.deletingLastPathComponent()
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .standardizedFileURL
            let relativeCandidate = sourceBase
                .appendingPathComponent(relativePath)
                .standardizedFileURL
                .resolvingSymlinksInPath()
                .standardizedFileURL
            if relativeCandidate.path.hasPrefix(rootPrefix),
               FileManager.default.fileExists(atPath: relativeCandidate.path) {
                return relativeCandidate
            }
        }

        let candidate = canonicalRoot
            .appendingPathComponent(relativePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL

        guard candidate.path.hasPrefix(rootPrefix) else { return nil }
        return candidate
    }

    @MainActor
    static func matchingStudyNotePDFTarget(
        for link: URL,
        pdfURL: URL,
        studyNoteURL: URL?,
        workspaceRoot: URL?,
        workspace: IPadWorkspaceCoordinator
    ) -> LeafspanPDFNavigationTarget? {
        guard let target = LeafspanPDFNavigationTarget(url: link) else {
            return nil
        }
        let linkedPDF: URL? = if let studyNoteURL,
                                 let matchedDoc = IPadMarkdownLinkResolver.resolve(
                                     link: link,
                                     sourceURL: studyNoteURL,
                                     workspace: workspace
                                 ) {
            matchedDoc.url
        } else if let workspaceRoot {
            resolveWorkspaceLink(link, root: workspaceRoot, relativeTo: studyNoteURL)
        } else {
            nil
        }
        guard let linkedPDF, sameFile(linkedPDF, pdfURL) else {
            return nil
        }
        return target
    }

    @MainActor
    static func matchingStudyNotePDFPage(
        for link: URL,
        pdfURL: URL,
        studyNoteURL: URL?,
        workspaceRoot: URL?,
        workspace: IPadWorkspaceCoordinator
    ) -> Int? {
        matchingStudyNotePDFTarget(
            for: link,
            pdfURL: pdfURL,
            studyNoteURL: studyNoteURL,
            workspaceRoot: workspaceRoot,
            workspace: workspace
        )?.page
    }

    static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
        ==
        rhs.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL.path
    }

    static func normalizedSingleLineExcerpt(_ rawText: String?) -> String {
        guard let rawText else { return "" }
        return LeafspanPreviewCodeFence.splitLinesNormalized(rawText)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func formattedCitation(
        url: URL,
        workspaceRoot: URL?,
        excerpt: String?,
        pageNumber: Int,
        anchor: LeafspanPDFSourceAnchor? = nil
    ) -> String {
        let ref: String
        if let workspaceRoot {
            let validAnchor = (anchor?.page == pageNumber) ? anchor : nil
            ref = LeafspanPDFPageReference.markdown(
                for: url,
                page: pageNumber,
                root: workspaceRoot,
                anchor: validAnchor
            ) ?? "p.\(pageNumber)"
        } else {
            ref = "p.\(pageNumber)"
        }
        let cleaned = excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleaned.isEmpty else { return ref }
        let quoted = LeafspanPreviewCodeFence.splitLinesNormalized(cleaned)
            .map { "> \($0)" }
            .joined(separator: "\n")
        return "\(quoted)\n\(ref)"
    }

    static func highlightsMarkdown(
        highlights: [IPadPDFHighlightItem],
        url: URL,
        workspaceRoot: URL?
    ) -> String {
        highlights.map { item in
            let anchor = item.annotation.type == "Text"
                ? nil
                : IPadPDFAnchorHelper.sourceAnchor(for: item.page, bounds: item.annotation.bounds, pageNumber: item.pageNumber)
            return formattedCitation(
                url: url,
                workspaceRoot: workspaceRoot,
                excerpt: item.excerpt,
                pageNumber: item.pageNumber,
                anchor: anchor
            )
        }.joined(separator: "\n\n")
    }

    static func createStudyNote(for pdfURL: URL) throws -> URL {
        let directory = pdfURL.deletingLastPathComponent()
        let title = pdfURL.deletingPathExtension().lastPathComponent
        let note = directory.appendingPathComponent(title + " - Notes.md")
        let isSymlink = (try? note.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
        guard !isSymlink else {
            throw LeafspanPathSecurityError.symlinkDetected(note.path)
        }
        if !FileManager.default.fileExists(atPath: note.path) {
            let markdown = "# " + title + "\n\n"
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: note)
        }
        return note
    }

    static func createStudyNoteAsync(for pdfURL: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try createStudyNote(for: pdfURL)
        }.value
    }

    enum ExplicitStudyNoteOutcome: Equatable {
        case openAndSelect(url: URL, kind: LeafspanDocumentKind, shouldRegisterDocument: Bool)
        case keepExisting(url: URL)
    }

    /// Resolves the target study note URL and presentation intent for explicit
    /// "New Study Note" / "Box Excerpt" actions without silently no-oping when a
    /// note (or handwritten `.leafnote`) already exists on disk.
    static func resolveExplicitMarkdownStudyNote(
        for pdfURL: URL,
        alreadyRegistered: (URL) -> Bool
    ) throws -> ExplicitStudyNoteOutcome {
        let noteURL = try createStudyNote(for: pdfURL)
        return .openAndSelect(
            url: noteURL,
            kind: .markdown,
            shouldRegisterDocument: !alreadyRegistered(noteURL)
        )
    }

    static func resolveEnsureStudyNote(
        for pdfURL: URL,
        currentStudyNoteURL: URL?,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        alreadyRegistered: (URL) -> Bool
    ) throws -> ExplicitStudyNoteOutcome {
        if let currentStudyNoteURL, fileExists(currentStudyNoteURL.path) {
            return .keepExisting(url: currentStudyNoteURL)
        }
        return try resolveExplicitMarkdownStudyNote(
            for: pdfURL,
            alreadyRegistered: alreadyRegistered
        )
    }

    static func createMindMapFromPDF(
        document: PDFDocument,
        pdfURL: URL,
        workspaceRoot: URL?
    ) throws -> URL {
        let projected = LeafspanPDFMindMapProjector.project(
            document: document,
            pdfURL: pdfURL,
            workspaceRoot: workspaceRoot
        )
        let directory = pdfURL.deletingLastPathComponent()
        let stem = projected.suggestedFilename.hasSuffix(".md")
            ? String(projected.suggestedFilename.dropLast(3))
            : projected.suggestedFilename
        var candidate = directory.appendingPathComponent("\(stem).md")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem) \(suffix).md")
            suffix += 1
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(projected.markdown.utf8), to: candidate)
        return candidate
    }

    static func createMindMapFromPDFAsync(
        document: PDFDocument,
        pdfURL: URL,
        workspaceRoot: URL?
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try createMindMapFromPDF(document: document, pdfURL: pdfURL, workspaceRoot: workspaceRoot)
        }.value
    }

    static func createHandwrittenStudyNote(for pdfURL: URL) async throws -> URL {
        let directory = pdfURL.deletingLastPathComponent()
        let title = pdfURL.deletingPathExtension().lastPathComponent
        let noteURL = directory.appendingPathComponent(title + " - Notes.leafnote")
        let isSymlink = (try? noteURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            || (try? FileManager.default.attributesOfItem(atPath: noteURL.path)[.type] as? FileAttributeType) == .typeSymbolicLink
        guard !isSymlink else {
            throw LeafspanPathSecurityError.symlinkDetected(noteURL.path)
        }
        if !FileManager.default.fileExists(atPath: noteURL.path) {
            let pageID = LeafspanInkPageID(rawValue: "page-1")
            let descriptor = LeafspanInkDocumentDescriptor(
                canvasMode: .paged,
                paperPreset: .a4,
                orientation: .portrait,
                pages: [
                    LeafspanInkPageDescriptor(
                        id: pageID,
                        coordinateSpace: LeafspanInkCoordinateSpace(
                            canvasSize: LeafspanInkPaperPreset.a4.canvasSize(orientation: .portrait)
                        )
                    )
                ],
                layers: [
                    LeafspanInkLayerDescriptor(
                        id: LeafspanInkLayerID(rawValue: "layer-page-1"),
                        pageID: pageID
                    )
                ]
            )
            let packageStore = LeafspanInkPackageStore(rootURL: noteURL)
            try await packageStore.createDocument(descriptor)
        }
        return noteURL
    }

    static func applyUndoEntry(
        _ entry: IPadPDFAnnotationUndoEntry,
        selectedAnnotation: inout IPadSelectedPDFAnnotation?
    ) -> IPadPDFAnnotationUndoEntry {
        switch entry {
        case .added(let pairs):
            for (page, ann) in pairs {
                page.removeAnnotation(ann)
                if selectedAnnotation?.annotation === ann {
                    selectedAnnotation = nil
                }
            }
            return .removed(pairs)
        case .removed(let pairs):
            for (page, ann) in pairs {
                page.addAnnotation(ann)
            }
            return .added(pairs)
        case .colorChanged(let page, let ann, let oldColor, let newColor):
            ann.color = oldColor
            return .colorChanged(page: page, annotation: ann, oldColor: newColor, newColor: oldColor)
        case .borderWidthChanged(let page, let ann, let oldWidth, let newWidth):
            let border = ann.border ?? PDFBorder()
            border.lineWidth = oldWidth
            ann.border = border
            return .borderWidthChanged(page: page, annotation: ann, oldWidth: newWidth, newWidth: oldWidth)
        case .contentsChanged(let page, let ann, let oldContents, let newContents):
            ann.contents = oldContents
            return .contentsChanged(page: page, annotation: ann, oldContents: newContents, newContents: oldContents)
        }
    }
}

extension IPadPDFDocumentHelpers {
    struct LoadedDocumentResult {
        let document: PDFDocument?
        let studyNoteURL: URL?
        let outlines: [IPadPDFOutlineItem]
        let highlights: [IPadPDFHighlightItem]
    }

    struct StudyNoteSyncResult: Equatable {
        let studyNoteURL: URL?
        let shouldShowStudyNote: Bool
    }

    static func isPDFPaneActive(
        hostActive: Bool,
        showsStudyNote: Bool,
        studyPane: IPadCompanionPane
    ) -> Bool {
        hostActive && (!showsStudyNote || studyPane == .primary)
    }

    static func isCompanionPaneActive(
        hostActive: Bool,
        showsStudyNote: Bool,
        studyPane: IPadCompanionPane
    ) -> Bool {
        hostActive && showsStudyNote && studyPane == .companion
    }

    static func paneForPrimaryInteraction(
        current: IPadCompanionPane,
        showsStudyNote: Bool
    ) -> IPadCompanionPane {
        showsStudyNote ? .primary : current
    }

    static func paneForCompanionInteraction(
        current: IPadCompanionPane,
        showsStudyNote: Bool
    ) -> IPadCompanionPane {
        showsStudyNote ? .companion : current
    }

    static func studyNotePreferenceKey(for pdfURL: URL) -> String {
        LeafspanWorkspacePreferenceCleanup.studyNotePrefix + pdfURL.standardizedFileURL.path
    }

    static func resolveStudyNoteURL(
        for pdfURL: URL,
        storedStudyNotePath: String?
    ) -> URL? {
        if let storedStudyNotePath,
           !storedStudyNotePath.isEmpty,
           FileManager.default.fileExists(atPath: storedStudyNotePath) {
            return URL(fileURLWithPath: storedStudyNotePath)
        }
        let adjacentSameStem = pdfURL.deletingPathExtension().appendingPathExtension("md")
        if FileManager.default.fileExists(atPath: adjacentSameStem.path) {
            return adjacentSameStem
        }
        let adjacentNotes = pdfURL.deletingLastPathComponent()
            .appendingPathComponent(pdfURL.deletingPathExtension().lastPathComponent + " - Notes.md")
        if FileManager.default.fileExists(atPath: adjacentNotes.path) {
            return adjacentNotes
        }
        return nil
    }

    static func reconcileStudyNoteState(
        pdfURL: URL,
        currentStudyNoteURL: URL?,
        showsStudyNote: Bool,
        companionDocumentID: String?,
        storedStudyNotePath: String?
    ) -> StudyNoteSyncResult {
        let resolvedStudyNote: URL?
        if let storedStudyNotePath,
           !storedStudyNotePath.isEmpty,
           FileManager.default.fileExists(atPath: storedStudyNotePath) {
            resolvedStudyNote = URL(fileURLWithPath: storedStudyNotePath)
        } else if let currentStudyNoteURL,
                  FileManager.default.fileExists(atPath: currentStudyNoteURL.path) {
            resolvedStudyNote = currentStudyNoteURL
        } else {
            resolvedStudyNote = resolveStudyNoteURL(for: pdfURL, storedStudyNotePath: nil)
        }

        guard showsStudyNote else {
            return StudyNoteSyncResult(studyNoteURL: resolvedStudyNote, shouldShowStudyNote: false)
        }
        guard let resolvedStudyNote else {
            return StudyNoteSyncResult(studyNoteURL: nil, shouldShowStudyNote: false)
        }
        guard let companionDocumentID,
              companionDocumentID == resolvedStudyNote.standardizedFileURL.path else {
            return StudyNoteSyncResult(studyNoteURL: resolvedStudyNote, shouldShowStudyNote: false)
        }
        return StudyNoteSyncResult(studyNoteURL: resolvedStudyNote, shouldShowStudyNote: true)
    }

    static func loadDocumentAndMetadata(
        url targetURL: URL,
        workspaceRoot: URL?,
        storedStudyNotePath: String?
    ) -> LoadedDocumentResult {
        let resolvedNote = resolveStudyNoteURL(for: targetURL, storedStudyNotePath: storedStudyNotePath)
        let pdf = IPadPDFDocumentMemoryCache.shared.load(url: targetURL)
        guard let pdf, pdf.pageCount > 0 else {
            return LoadedDocumentResult(document: nil, studyNoteURL: resolvedNote, outlines: [], highlights: [])
        }
        guard !pdf.isLocked else { return LoadedDocumentResult(document: pdf, studyNoteURL: resolvedNote, outlines: [], highlights: []) }
        let sidecarRecords = LeafspanPDFAnnotationInterop.loadSidecarRecords(
            for: targetURL,
            in: workspaceRoot
        )
        LeafspanPDFAnnotationInterop.applySidecarRecords(sidecarRecords, to: pdf)
        let outlines = IPadPDFOutlineItem.extract(from: pdf)
        let highlights = IPadPDFHighlightItem.extract(from: pdf)
        return LoadedDocumentResult(document: pdf, studyNoteURL: resolvedNote, outlines: outlines, highlights: highlights)
    }

    static func search(in doc: PDFDocument, query trimmed: String) -> [IPadPDFSearchHit] {
        guard !doc.isLocked else { return [] }
        let rawMatches = doc.findString(trimmed, withOptions: .caseInsensitive)
        guard !Task.isCancelled else { return [] }
        var collected: [IPadPDFSearchHit] = []
        collected.reserveCapacity(min(rawMatches.count, 100))
        for (idx, sel) in rawMatches.prefix(100).enumerated() {
            if Task.isCancelled { break }
            guard let page = sel.pages.first else { continue }
            let pageIndex = doc.index(for: page)
            guard pageIndex != NSNotFound else { continue }
            let lineSel = sel.copy() as? PDFSelection
            lineSel?.extendForLineBoundaries()
            let rawText = (lineSel?.string ?? sel.string ?? trimmed)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            collected.append(IPadPDFSearchHit(
                id: "\(idx)-\(pageIndex)",
                pageNumber: pageIndex + 1,
                excerpt: rawText.isEmpty ? trimmed : rawText,
                selection: sel
            ))
        }
        return collected
    }

    static func applyNoteDraft(
        _ draft: IPadPDFNoteDraft,
        text: String,
        selectedAnnotation: inout IPadSelectedPDFAnnotation?
    ) -> (undoEntry: IPadPDFAnnotationUndoEntry, statusMessage: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = draft.existingAnnotation {
            let oldContents = existing.contents
            let newContents: String? = trimmed.isEmpty ? nil : trimmed
            guard oldContents != newContents else { return nil }
            existing.contents = newContents
            if selectedAnnotation?.annotation === existing {
                selectedAnnotation = IPadSelectedPDFAnnotation(
                    page: draft.page,
                    annotation: existing,
                    excerpt: selectedAnnotation?.excerpt ?? ""
                )
            }
            return (
                .contentsChanged(page: draft.page, annotation: existing, oldContents: oldContents, newContents: newContents),
                String(localized: "Note updated")
            )
        } else {
            guard !trimmed.isEmpty else { return nil }
            let mediaBox = draft.page.bounds(for: .cropBox)
            let noteRect = CGRect(x: mediaBox.midX - 14, y: mediaBox.midY - 14, width: 28, height: 28)
            let ann = PDFAnnotation(bounds: noteRect, forType: .text, withProperties: nil)
            ann.color = UIColor.systemYellow
            ann.contents = trimmed
            draft.page.addAnnotation(ann)
            return (.added([(draft.page, ann)]), String(localized: "Note added"))
        }
    }

    static func clearInk(onPage currentPage: Int, in doc: PDFDocument) -> [(PDFPage, PDFAnnotation)] {
        guard !doc.isLocked else { return [] }
        let index = min(max(0, currentPage - 1), max(0, doc.pageCount - 1))
        guard let page = doc.page(at: index) else { return [] }
        let inks = page.annotations.filter { $0.type == "Ink" && !isTransientOverlayAnnotation($0) }
        var removed: [(PDFPage, PDFAnnotation)] = []
        for ann in inks {
            page.removeAnnotation(ann)
            removed.append((page, ann))
        }
        return removed
    }
}


extension IPadPDFDocumentHelpers {
    static func formatQuoteBlock(
        excerpt: String,
        pdfURL: URL,
        pageNumber: Int,
        workspaceRoot: URL?,
        anchor: LeafspanPDFSourceAnchor? = nil
    ) -> String {
        formattedCitation(
            url: pdfURL,
            workspaceRoot: workspaceRoot,
            excerpt: excerpt,
            pageNumber: pageNumber,
            anchor: anchor
        )
    }

    static func isTransientOverlayAnnotation(_ ann: PDFAnnotation) -> Bool {
        guard let userName = ann.userName else { return false }
        return userName.hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix)
            || userName.hasPrefix(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)
    }

    @MainActor
    static func cleanDataRepresentation(of doc: PDFDocument) -> Data? {
        guard !doc.isLocked else { return nil }
        var detached: [(PDFPage, PDFAnnotation)] = []
        for idx in 0..<doc.pageCount {
            guard let page = doc.page(at: idx) else { continue }
            for ann in page.annotations where isTransientOverlayAnnotation(ann) {
                detached.append((page, ann))
            }
        }
        for (page, ann) in detached {
            page.removeAnnotation(ann)
        }
        defer {
            for (page, ann) in detached {
                page.addAnnotation(ann)
            }
        }
        return doc.dataRepresentation()
    }

    static func persistPDFDocument(_ doc: PDFDocument, to targetURL: URL) async -> Bool {
        guard !doc.isLocked else { return false }
        let ok: Bool
        if let cleanData = await cleanDataRepresentation(of: doc) {
            ok = await IPadPDFWriteCoordinator.shared.writeData(cleanData, to: targetURL)
        } else {
            ok = await IPadPDFWriteCoordinator.shared.write(doc, to: targetURL)
        }
        if ok {
            IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL)
            IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
        }
        return ok
    }

    static func saveRegionExcerptAsync(
        image: UIImage,
        pdfURL: URL,
        page: Int,
        targetDirectory: URL,
        root: URL
    ) async throws -> String? {
        try await Task.detached(priority: .userInitiated) { () -> String? in
            guard let pngData = image.pngData() else { return nil }
            return try LeafspanPDFStudyHelper.saveRegionExcerptPNG(
                pngData,
                pdfURL: pdfURL,
                page: page,
                targetDirectory: targetDirectory,
                root: root
            )
        }.value
    }
}

enum IPadPDFHighlightsPresentationKind: Equatable {
    case sheet
    case popover
}

enum IPadPDFHighlightsFollowUpPolicy {
    struct PendingNoteEdit {
        let draft: IPadPDFNoteDraft
        let text: String
    }

    struct NoteEditPlan {
        let shouldDismissHighlights: Bool
        let pendingNoteEdit: PendingNoteEdit?
        let shouldSchedulePopoverFollowUp: Bool
    }

    static func presentationKind(isCompact: Bool) -> IPadPDFHighlightsPresentationKind {
        isCompact ? .sheet : .popover
    }

    static func planNoteEdit(
        _ edit: PendingNoteEdit,
        isCompact: Bool
    ) -> NoteEditPlan {
        NoteEditPlan(
            shouldDismissHighlights: true,
            pendingNoteEdit: edit,
            shouldSchedulePopoverFollowUp: !isCompact
        )
    }

    static func consumePendingNoteEdit(_ pending: inout PendingNoteEdit?) -> PendingNoteEdit? {
        defer { pending = nil }
        return pending
    }
}

@MainActor
final class IPadPDFHighlightsFollowUpController: ObservableObject {
    private var pendingNoteEdit: IPadPDFHighlightsFollowUpPolicy.PendingNoteEdit?
    private var pendingPresenter: ((IPadPDFNoteDraft, String) -> Void)?
    private var pendingDeferredAction: (() -> Void)?
    private var popoverFollowUpTask: Task<Void, Never>?

    var hasPendingNoteEdit: Bool {
        pendingNoteEdit != nil
    }

    var hasPendingAction: Bool {
        pendingNoteEdit != nil || pendingDeferredAction != nil
    }

    func requestNoteEdit(
        for item: IPadPDFHighlightItem,
        isCompact: Bool,
        dismissHighlights: () -> Void,
        presentNoteEditor: @escaping (IPadPDFNoteDraft, String) -> Void
    ) {
        cancelPending()
        let edit = IPadPDFHighlightsFollowUpPolicy.PendingNoteEdit(
            draft: IPadPDFNoteDraft(
                page: item.page,
                existingAnnotation: item.annotation,
                excerpt: item.excerpt
            ),
            text: item.annotation.contents ?? ""
        )
        let plan = IPadPDFHighlightsFollowUpPolicy.planNoteEdit(edit, isCompact: isCompact)
        pendingNoteEdit = plan.pendingNoteEdit
        pendingPresenter = presentNoteEditor
        if plan.shouldDismissHighlights {
            dismissHighlights()
        }
        if plan.shouldSchedulePopoverFollowUp {
            popoverFollowUpTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                self?.flushPending()
            }
        }
    }

    func requestDeferredAction(
        isCompact: Bool,
        dismissHighlights: () -> Void,
        perform: @escaping () -> Void
    ) {
        cancelPending()
        guard isCompact else {
            dismissHighlights()
            perform()
            return
        }
        pendingDeferredAction = perform
        dismissHighlights()
    }

    func handleHighlightsDismissed() {
        flushPending()
    }

    func cancelPending() {
        popoverFollowUpTask?.cancel()
        popoverFollowUpTask = nil
        pendingNoteEdit = nil
        pendingPresenter = nil
        pendingDeferredAction = nil
    }

    private func flushPending() {
        popoverFollowUpTask?.cancel()
        popoverFollowUpTask = nil
        if let pending = IPadPDFHighlightsFollowUpPolicy.consumePendingNoteEdit(&pendingNoteEdit) {
            let presenter = pendingPresenter
            pendingPresenter = nil
            pendingDeferredAction = nil
            presenter?(pending.draft, pending.text)
            return
        }
        pendingPresenter = nil
        if let action = pendingDeferredAction {
            pendingDeferredAction = nil
            action()
        }
    }
}
