import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

actor IPadPDFWriteCoordinator {
    static let shared = IPadPDFWriteCoordinator()

    func write(_ doc: PDFDocument, to targetURL: URL) -> Bool {
        (try? writeThrowing(doc, to: targetURL)) != nil
    }

    func writeData(_ data: Data, to targetURL: URL) -> Bool {
        (try? writeDataThrowing(data, to: targetURL)) != nil
    }

    func writeThrowing(_ doc: PDFDocument, to targetURL: URL) throws {
        guard !doc.isLocked else { throw CocoaError(.fileWriteNoPermission) }
        try writeTempFileThrowing(to: targetURL) { tempURL in
            guard doc.write(to: tempURL) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    func writeDataThrowing(_ data: Data, to targetURL: URL) throws {
        try writeTempFileThrowing(to: targetURL) { tempURL in
            try data.write(to: tempURL, options: .atomic)
        }
    }

    func performSerialized<T: Sendable>(_ operation: () throws -> T) throws -> T {
        try operation()
    }

    private func writeTempFileThrowing(to targetURL: URL, populate: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let normalizedTarget = targetURL.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: normalizedTarget, fileManager: fm) else {
            throw LeafspanPathSecurityError.symlinkDetected(normalizedTarget.path)
        }
        if !fm.fileExists(atPath: normalizedTarget.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: normalizedTarget, fileManager: fm) {
            throw LeafspanFrontmatterTagError.evictedPlaceholder
        }
        let dir = normalizedTarget.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        try populate(tempURL)

        let scoped = targetURL.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                targetURL.stopAccessingSecurityScopedResource()
            }
        }

        var coordinationError: NSError?
        var replaceError: Error?
        var replaced = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: targetURL,
            options: .forReplacing,
            error: &coordinationError
        ) { coordinatedURL in
            do {
                guard !LeafspanPathSecurity.isSymbolicLink(at: coordinatedURL, fileManager: fm) else {
                    replaceError = LeafspanPathSecurityError.symlinkDetected(coordinatedURL.path)
                    replaced = false
                    return
                }
                if !fm.fileExists(atPath: coordinatedURL.path),
                   LeafspanCloudFileInspector.hasEvictedPlaceholder(at: coordinatedURL, fileManager: fm) {
                    replaceError = LeafspanFrontmatterTagError.evictedPlaceholder
                    replaced = false
                    return
                }
                _ = try fm.replaceItemAt(coordinatedURL, withItemAt: tempURL)
                replaced = true
            } catch {
                replaceError = error
                replaced = false
            }
        }
        if replaced && coordinationError == nil {
            return
        }
        if let securityError = replaceError as? LeafspanPathSecurityError {
            throw securityError
        }
        if let tagError = replaceError as? LeafspanFrontmatterTagError, tagError == .evictedPlaceholder {
            throw tagError
        }
        guard !LeafspanPathSecurity.isSymbolicLink(at: normalizedTarget, fileManager: fm),
              fm.fileExists(atPath: normalizedTarget.path) else {
            throw coordinationError ?? replaceError ?? CocoaError(.fileWriteUnknown)
        }
        do {
            _ = try fm.replaceItemAt(normalizedTarget, withItemAt: tempURL)
        } catch {
            throw error
        }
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

enum IPadPDFLoadFailureState: Equatable {
    case generic
    case cloudEvicted
}

enum IPadPDFLoadHelper {
    struct LoadedDocumentResult {
        let document: PDFDocument?
        let studyNoteURL: URL?
        let outlines: [IPadPDFOutlineItem]
        let highlights: [IPadPDFHighlightItem]
        let failureState: IPadPDFLoadFailureState?
    }

    static func loadDocumentAndMetadata(
        url targetURL: URL,
        workspaceRoot: URL?,
        storedStudyNotePath: String?
    ) -> LoadedDocumentResult {
        let resolvedNote = IPadPDFDocumentHelpers.resolveStudyNoteURL(
            for: targetURL,
            storedStudyNotePath: storedStudyNotePath
        )
        let pdf = IPadPDFDocumentMemoryCache.shared.load(url: targetURL)
        guard let pdf, pdf.pageCount > 0 else {
            let isCloudEvicted = IPadCoordinatedFileReader.isEvictedPlaceholder(at: targetURL)
            return LoadedDocumentResult(
                document: nil,
                studyNoteURL: resolvedNote,
                outlines: [],
                highlights: [],
                failureState: isCloudEvicted ? .cloudEvicted : .generic
            )
        }
        guard !pdf.isLocked else {
            return LoadedDocumentResult(
                document: pdf,
                studyNoteURL: resolvedNote,
                outlines: [],
                highlights: [],
                failureState: nil
            )
        }
        let sidecarRecords = LeafspanPDFAnnotationInterop.loadSidecarRecords(
            for: targetURL,
            in: workspaceRoot
        )
        LeafspanPDFAnnotationInterop.applySidecarRecords(sidecarRecords, to: pdf)
        let outlines = IPadPDFOutlineItem.extract(from: pdf)
        let highlights = IPadPDFHighlightItem.extract(from: pdf)
        return LoadedDocumentResult(
            document: pdf,
            studyNoteURL: resolvedNote,
            outlines: outlines,
            highlights: highlights,
            failureState: nil
        )
    }
}

extension IPadPDFDocumentHelpers {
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
        let bgToken = await IPadBackgroundTaskGuard.begin(named: "com.moretea.pks.notes.save.pdf")
        defer { bgToken.end() }
        let cleanData = await cleanDataRepresentation(of: doc)
        do {
            try await IPadTransientSaveRetryPolicy.default.execute {
                if let cleanData {
                    try await IPadPDFWriteCoordinator.shared.writeDataThrowing(cleanData, to: targetURL)
                } else {
                    try await IPadPDFWriteCoordinator.shared.writeThrowing(doc, to: targetURL)
                }
            }
            IPadPDFDocumentMemoryCache.shared.invalidate(url: targetURL)
            IPadShelfThumbnailCache.shared.invalidate(url: targetURL)
            return true
        } catch {
            return false
        }
    }
}
