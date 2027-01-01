import AppKit
import Foundation
import LeafspanShared
import PDFKit
import SwiftUI

enum PDFHighlightColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case yellow
    case green
    case blue
    case pink

    var id: String { rawValue }

    var swiftUIColor: Color {
        switch self {
        case .yellow: return Color(red: 0.96, green: 0.78, blue: 0.22)
        case .green: return Color(red: 0.32, green: 0.76, blue: 0.48)
        case .blue: return Color(red: 0.30, green: 0.62, blue: 0.96)
        case .pink: return Color(red: 0.94, green: 0.44, blue: 0.58)
        }
    }

    var pdfNSColor: NSColor {
        switch self {
        case .yellow: return NSColor(srgbRed: 0.99, green: 0.86, blue: 0.32, alpha: 0.30)
        case .green: return NSColor(srgbRed: 0.36, green: 0.80, blue: 0.50, alpha: 0.26)
        case .blue: return NSColor(srgbRed: 0.34, green: 0.66, blue: 0.96, alpha: 0.24)
        case .pink: return NSColor(srgbRed: 0.95, green: 0.48, blue: 0.64, alpha: 0.26)
        }
    }

    func label(language: AppLanguage) -> String {
        switch self {
        case .yellow: return language.localized(en: "Yellow", zh: "黄色", ja: "イエロー")
        case .green: return language.localized(en: "Green", zh: "绿色", ja: "グリーン")
        case .blue: return language.localized(en: "Blue", zh: "蓝色", ja: "ブルー")
        case .pink: return language.localized(en: "Pink", zh: "粉色", ja: "ピンク")
        }
    }

    func label(chinese: Bool) -> String {
        label(language: chinese ? .simplifiedChinese : .english)
    }
}

struct PDFStudyAnnotation: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let pdfKey: String
    let page: Int
    let quote: String
    var note: String
    var color: PDFHighlightColor
    let anchorFragment: String?
    let createdAt: Date
    var kind: LeafspanPDFMarkupKind?
    var isEmbedded: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, pdfKey, page, quote, note, color, anchorFragment, createdAt, kind
    }

    var anchor: PDFSourceAnchor? {
        guard let anchorFragment, !anchorFragment.isEmpty,
              let syntheticURL = URL(string: "leafspan.pdf#\(anchorFragment)") else {
            return nil
        }
        return PDFPageReference.anchor(from: syntheticURL)
    }

    init(
        id: UUID = UUID(),
        pdfKey: String,
        page: Int,
        quote: String,
        note: String = "",
        color: PDFHighlightColor = .yellow,
        anchor: PDFSourceAnchor? = nil,
        createdAt: Date = Date(),
        kind: LeafspanPDFMarkupKind? = nil,
        isEmbedded: Bool = false
    ) {
        self.id = id
        self.pdfKey = pdfKey
        self.page = page
        self.quote = quote
        self.note = note
        self.color = color
        self.anchorFragment = anchor?.fragment
        self.createdAt = createdAt
        self.kind = kind
        self.isEmbedded = isEmbedded
    }
}

struct PDFCitedRegion: Identifiable, Equatable, Sendable {
    let id: String
    let sourceNote: URL
    let sourceTitle: String
    let lineIndex: Int
    let anchor: PDFSourceAnchor
    let excerpt: String

    init(
        id: String,
        sourceNote: URL,
        sourceTitle: String,
        lineIndex: Int,
        anchor: PDFSourceAnchor,
        excerpt: String = ""
    ) {
        self.id = id
        self.sourceNote = sourceNote
        self.sourceTitle = sourceTitle
        self.lineIndex = lineIndex
        self.anchor = anchor
        self.excerpt = excerpt
    }
}

/// Sidecar annotation store per workspace (`<root>/.leafspan/pdf-annotations.json`).
/// Keeps original PDF files untouched while rendering live PDFKit highlights and
/// enabling centralized review and one-click export to Markdown notes.
@MainActor
final class PDFAnnotationStore: ObservableObject {
    private enum PendingPathMutation: Sendable {
        case remove(item: URL, root: URL)
        case replace(old: URL, new: URL, root: URL)
    }

    private enum AnnotationMutation: Equatable, Sendable {
        case add(PDFStudyAnnotation)
        case delete(PDFStudyAnnotation, index: Int)
        case updateNote(id: UUID, oldNote: String, newNote: String)
        case updateColor(id: UUID, oldColor: PDFHighlightColor, newColor: PDFHighlightColor)

        func rebasing(pdfKey newKey: String) -> AnnotationMutation {
            switch self {
            case .add(let item):
                return .add(Self.rebased(item, pdfKey: newKey))
            case .delete(let item, let index):
                return .delete(Self.rebased(item, pdfKey: newKey), index: index)
            case .updateNote, .updateColor:
                return self
            }
        }

        private static func rebased(_ item: PDFStudyAnnotation, pdfKey: String) -> PDFStudyAnnotation {
            PDFStudyAnnotation(
                id: item.id,
                pdfKey: pdfKey,
                page: item.page,
                quote: item.quote,
                note: item.note,
                color: item.color,
                anchor: item.anchor,
                createdAt: item.createdAt,
                kind: item.kind,
                isEmbedded: item.isEmbedded
            )
        }
    }

    static let maxUndoHistoryPerPDF = 100

    @Published private(set) var annotationsByPDF: [String: [PDFStudyAnnotation]] = [:]
    @Published private(set) var embeddedByPDF: [String: [PDFStudyAnnotation]] = [:]
    @Published private(set) var historyRevision: UInt64 = 0
    private var undoStacksByPDF: [String: [AnnotationMutation]] = [:]
    private var redoStacksByPDF: [String: [AnnotationMutation]] = [:]
    private var loadedRootPath: String?
    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var deletedIDsDuringLoad: Set<UUID> = []
    private var pendingPathMutationsDuringLoad: [PendingPathMutation] = []
    private var hasInFlightMutationDuringLoad = false

    private struct StorageEnvelope: Codable {
        let version: Int
        let annotations: [String: [PDFStudyAnnotation]]
    }

    static func pdfKey(for pdf: URL, in root: URL?) -> String {
        let canonicalPDF = pdf.standardizedFileURL.resolvingSymlinksInPath()
        if let root {
            let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath()
            if canonicalPDF.path.hasPrefix(canonicalRoot.path + "/") {
                return String(canonicalPDF.path.dropFirst(canonicalRoot.path.count + 1))
            }
        }
        return canonicalPDF.path
    }

    nonisolated private static func storeURL(for root: URL) -> URL {
        root.standardizedFileURL
            .appendingPathComponent(".leafspan", isDirectory: true)
            .appendingPathComponent("pdf-annotations.json", isDirectory: false)
    }

    func load(for root: URL?) {
        let nextPath = root?.standardizedFileURL.path
        guard nextPath != loadedRootPath else { return }
        loadedRootPath = nextPath
        loadTask?.cancel()
        loadTask = nil
        saveTask?.cancel()
        saveTask = nil
        deletedIDsDuringLoad.removeAll()
        pendingPathMutationsDuringLoad.removeAll()
        hasInFlightMutationDuringLoad = false
        clearAllHistory()

        if !annotationsByPDF.isEmpty {
            annotationsByPDF = [:]
        }

        guard let root else { return }
        let rootURL = root.standardizedFileURL
        loadTask = Task { @MainActor [weak self] in
            let worker = Task.detached(priority: .userInitiated) { () -> [String: [PDFStudyAnnotation]] in
                Self.readAnnotationsFromDisk(in: rootURL)
            }
            let decoded = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, !Task.isCancelled, self.loadedRootPath == nextPath else { return }
            self.loadTask = nil
            let deletedIDs = self.deletedIDsDuringLoad
            let pathMutations = self.pendingPathMutationsDuringLoad
            let hadMutations = self.hasInFlightMutationDuringLoad
            self.deletedIDsDuringLoad.removeAll()
            self.pendingPathMutationsDuringLoad.removeAll()
            self.hasInFlightMutationDuringLoad = false

            let merged = Self.mergeLoadedAnnotations(
                decoded,
                withCurrent: self.annotationsByPDF,
                deletedIDs: deletedIDs,
                pathMutations: pathMutations
            )
            if merged != self.annotationsByPDF {
                self.annotationsByPDF = merged
            }
            if hadMutations && merged != decoded {
                self.scheduleSave(for: rootURL)
            }
        }
    }

    func removePath(_ item: URL, in root: URL?) {
        guard let root else { return }
        let rootURL = root.standardizedFileURL
        if loadTask != nil {
            pendingPathMutationsDuringLoad.append(.remove(item: item, root: rootURL))
            hasInFlightMutationDuringLoad = true
        }
        removeHistory(forPath: item, in: rootURL)
        let changed = Self.applyRemovePath(item, in: rootURL, to: &annotationsByPDF)
        if changed {
            scheduleSave(for: rootURL)
        }
    }

    func replacePath(_ old: URL, with new: URL, in root: URL?) {
        guard let root else { return }
        let rootURL = root.standardizedFileURL
        if loadTask != nil {
            pendingPathMutationsDuringLoad.append(.replace(old: old, new: new, root: rootURL))
            hasInFlightMutationDuringLoad = true
        }
        rebaseHistory(old: old, new: new, in: rootURL)
        let changed = Self.applyReplacePath(old, with: new, in: rootURL, to: &annotationsByPDF)
        if changed {
            scheduleSave(for: rootURL)
        }
    }

    func annotations(for pdf: URL, in root: URL?) -> [PDFStudyAnnotation] {
        let key = Self.pdfKey(for: pdf, in: root)
        let sidecar = annotationsByPDF[key] ?? []
        let embedded = embeddedByPDF[key] ?? []
        let merged = sidecar + embedded
        return merged.sorted { lhs, rhs in
            if lhs.page != rhs.page { return lhs.page < rhs.page }
            return lhs.createdAt < rhs.createdAt
        }
    }

    func sidecarRecords(for pdf: URL, in root: URL?) -> [LeafspanPDFStudyRecord] {
        let key = Self.pdfKey(for: pdf, in: root)
        return (annotationsByPDF[key] ?? []).map { item in
            LeafspanPDFStudyRecord(
                id: item.id,
                pdfKey: item.pdfKey,
                page: item.page,
                quote: item.quote,
                note: item.note,
                color: LeafspanPDFHighlightColor(rawValue: item.color.rawValue) ?? .yellow,
                anchorFragment: item.anchorFragment,
                createdAt: item.createdAt,
                kind: item.kind
            )
        }
    }

    /// Scans native embedded PDFKit annotations (e.g., created on iPadOS or Preview)
    /// and merges them into the in-memory view/export model without polluting sidecar JSON.
    func syncEmbeddedAnnotations(from document: PDFDocument?, for pdf: URL, in root: URL?) {
        let key = Self.pdfKey(for: pdf, in: root)
        guard let document else {
            if embeddedByPDF[key] != nil {
                embeddedByPDF.removeValue(forKey: key)
            }
            return
        }
        let existingSidecar = sidecarRecords(for: pdf, in: root)
        let extracted = LeafspanPDFAnnotationInterop.extractEmbeddedRecords(
            from: document,
            pdfKey: key,
            excluding: existingSidecar
        )
        let converted: [PDFStudyAnnotation] = extracted.map { rec in
            let anchor: PDFSourceAnchor?
            if let fragment = rec.anchorFragment,
               let syntheticURL = URL(string: "leafspan.pdf#\(fragment)") {
                anchor = PDFPageReference.anchor(from: syntheticURL)
            } else {
                anchor = nil
            }
            return PDFStudyAnnotation(
                id: rec.id,
                pdfKey: rec.pdfKey,
                page: rec.page,
                quote: rec.quote,
                note: rec.note,
                color: PDFHighlightColor(rawValue: rec.color.rawValue) ?? .yellow,
                anchor: anchor,
                createdAt: rec.createdAt,
                kind: rec.kind,
                isEmbedded: true
            )
        }
        if converted.isEmpty {
            if embeddedByPDF[key] != nil {
                embeddedByPDF.removeValue(forKey: key)
            }
        } else if embeddedByPDF[key] != converted {
            embeddedByPDF[key] = converted
        }
    }

    @discardableResult
    func add(
        pdf: URL,
        in root: URL?,
        page: Int,
        quote: String,
        note: String = "",
        color: PDFHighlightColor = .yellow,
        anchor: PDFSourceAnchor?
    ) -> PDFStudyAnnotation {
        let key = Self.pdfKey(for: pdf, in: root)
        let entry = PDFStudyAnnotation(
            pdfKey: key,
            page: max(1, page),
            quote: quote.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            color: color,
            anchor: anchor
        )
        var list = annotationsByPDF[key] ?? []
        list.append(entry)
        annotationsByPDF[key] = list
        recordUndo(.add(entry), forKey: key)
        if loadTask != nil {
            deletedIDsDuringLoad.remove(entry.id)
            hasInFlightMutationDuringLoad = true
        }
        scheduleSave(for: root)
        AppReviewPromptPolicy.shared.recordPositiveMilestone()
        return entry
    }

    func updateNote(id: UUID, for pdf: URL, in root: URL?, note: String) {
        let key = Self.pdfKey(for: pdf, in: root)
        guard var list = annotationsByPDF[key],
              let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let normalized = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = list[idx].note
        guard previous != normalized else { return }
        list[idx].note = normalized
        annotationsByPDF[key] = list
        recordUndo(.updateNote(id: id, oldNote: previous, newNote: normalized), forKey: key)
        if loadTask != nil {
            hasInFlightMutationDuringLoad = true
        }
        scheduleSave(for: root)
    }

    func updateColor(id: UUID, for pdf: URL, in root: URL?, color: PDFHighlightColor) {
        let key = Self.pdfKey(for: pdf, in: root)
        guard var list = annotationsByPDF[key],
              let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let previous = list[idx].color
        guard previous != color else { return }
        list[idx].color = color
        annotationsByPDF[key] = list
        recordUndo(.updateColor(id: id, oldColor: previous, newColor: color), forKey: key)
        if loadTask != nil {
            hasInFlightMutationDuringLoad = true
        }
        scheduleSave(for: root)
    }

    func delete(id: UUID, for pdf: URL, in root: URL?) {
        let key = Self.pdfKey(for: pdf, in: root)
        if loadTask != nil {
            deletedIDsDuringLoad.insert(id)
            hasInFlightMutationDuringLoad = true
        }
        guard var list = annotationsByPDF[key],
              let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let removed = list.remove(at: idx)
        if list.isEmpty {
            annotationsByPDF.removeValue(forKey: key)
        } else {
            annotationsByPDF[key] = list
        }
        recordUndo(.delete(removed, index: idx), forKey: key)
        scheduleSave(for: root)
    }

    func canUndo(for pdf: URL, in root: URL?) -> Bool {
        let key = Self.pdfKey(for: pdf, in: root)
        return !(undoStacksByPDF[key]?.isEmpty ?? true)
    }

    func canRedo(for pdf: URL, in root: URL?) -> Bool {
        let key = Self.pdfKey(for: pdf, in: root)
        return !(redoStacksByPDF[key]?.isEmpty ?? true)
    }

    @discardableResult
    func undo(for pdf: URL, in root: URL?) -> Bool {
        let key = Self.pdfKey(for: pdf, in: root)
        guard var stack = undoStacksByPDF[key], let mutation = stack.popLast() else {
            return false
        }
        if stack.isEmpty {
            undoStacksByPDF.removeValue(forKey: key)
        } else {
            undoStacksByPDF[key] = stack
        }
        applyMutation(mutation, isUndo: true, key: key)
        var redoStack = redoStacksByPDF[key] ?? []
        redoStack.append(mutation)
        if redoStack.count > Self.maxUndoHistoryPerPDF {
            redoStack.removeFirst(redoStack.count - Self.maxUndoHistoryPerPDF)
        }
        redoStacksByPDF[key] = redoStack
        historyRevision &+= 1
        scheduleSave(for: root)
        return true
    }

    @discardableResult
    func redo(for pdf: URL, in root: URL?) -> Bool {
        let key = Self.pdfKey(for: pdf, in: root)
        guard var stack = redoStacksByPDF[key], let mutation = stack.popLast() else {
            return false
        }
        if stack.isEmpty {
            redoStacksByPDF.removeValue(forKey: key)
        } else {
            redoStacksByPDF[key] = stack
        }
        applyMutation(mutation, isUndo: false, key: key)
        var undoStack = undoStacksByPDF[key] ?? []
        undoStack.append(mutation)
        if undoStack.count > Self.maxUndoHistoryPerPDF {
            undoStack.removeFirst(undoStack.count - Self.maxUndoHistoryPerPDF)
        }
        undoStacksByPDF[key] = undoStack
        historyRevision &+= 1
        scheduleSave(for: root)
        return true
    }

    func searchAnnotations(
        for pdf: URL,
        in root: URL?,
        query: String,
        color: PDFHighlightColor? = nil
    ) -> [PDFStudyAnnotation] {
        let base = annotations(for: pdf, in: root)
        return Self.filterAnnotations(base, query: query, color: color)
    }

    func searchAllAnnotations(
        query: String,
        color: PDFHighlightColor? = nil
    ) -> [PDFStudyAnnotation] {
        var all: [PDFStudyAnnotation] = []
        for items in annotationsByPDF.values {
            all.append(contentsOf: items)
        }
        for items in embeddedByPDF.values {
            all.append(contentsOf: items)
        }
        let sorted = all.sorted { lhs, rhs in
            if lhs.pdfKey != rhs.pdfKey { return lhs.pdfKey < rhs.pdfKey }
            if lhs.page != rhs.page { return lhs.page < rhs.page }
            return lhs.createdAt < rhs.createdAt
        }
        return Self.filterAnnotations(sorted, query: query, color: color)
    }

    nonisolated static func filterAnnotations(
        _ annotations: [PDFStudyAnnotation],
        query: String,
        color: PDFHighlightColor? = nil
    ) -> [PDFStudyAnnotation] {
        let colorFiltered = color == nil ? annotations : annotations.filter { $0.color == color }
        let terms = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map { String($0) }
        guard !terms.isEmpty else { return colorFiltered }
        return colorFiltered.filter { item in
            let pageToken = "p.\(item.page) p\(item.page) \(item.page)"
            return terms.allSatisfy { term in
                item.note.localizedStandardContains(term)
                    || item.quote.localizedStandardContains(term)
                    || pageToken.localizedStandardContains(term)
            }
        }
    }

    private func recordUndo(_ mutation: AnnotationMutation, forKey key: String) {
        var stack = undoStacksByPDF[key] ?? []
        stack.append(mutation)
        if stack.count > Self.maxUndoHistoryPerPDF {
            stack.removeFirst(stack.count - Self.maxUndoHistoryPerPDF)
        }
        undoStacksByPDF[key] = stack
        redoStacksByPDF.removeValue(forKey: key)
        historyRevision &+= 1
    }

    private func applyMutation(_ mutation: AnnotationMutation, isUndo: Bool, key: String) {
        var list = annotationsByPDF[key] ?? []
        switch mutation {
        case .add(let item):
            if isUndo {
                list.removeAll { $0.id == item.id }
                if loadTask != nil {
                    deletedIDsDuringLoad.insert(item.id)
                    hasInFlightMutationDuringLoad = true
                }
            } else {
                if !list.contains(where: { $0.id == item.id }) {
                    list.append(item)
                }
                if loadTask != nil {
                    deletedIDsDuringLoad.remove(item.id)
                    hasInFlightMutationDuringLoad = true
                }
            }
        case .delete(let item, let index):
            if isUndo {
                if !list.contains(where: { $0.id == item.id }) {
                    let insertIndex = min(max(0, index), list.count)
                    list.insert(item, at: insertIndex)
                }
                if loadTask != nil {
                    deletedIDsDuringLoad.remove(item.id)
                    hasInFlightMutationDuringLoad = true
                }
            } else {
                list.removeAll { $0.id == item.id }
                if loadTask != nil {
                    deletedIDsDuringLoad.insert(item.id)
                    hasInFlightMutationDuringLoad = true
                }
            }
        case .updateNote(let id, let oldNote, let newNote):
            if let idx = list.firstIndex(where: { $0.id == id }) {
                list[idx].note = isUndo ? oldNote : newNote
                if loadTask != nil {
                    hasInFlightMutationDuringLoad = true
                }
            }
        case .updateColor(let id, let oldColor, let newColor):
            if let idx = list.firstIndex(where: { $0.id == id }) {
                list[idx].color = isUndo ? oldColor : newColor
                if loadTask != nil {
                    hasInFlightMutationDuringLoad = true
                }
            }
        }
        if list.isEmpty {
            annotationsByPDF.removeValue(forKey: key)
        } else {
            annotationsByPDF[key] = list
        }
    }

    private func clearAllHistory() {
        guard !undoStacksByPDF.isEmpty || !redoStacksByPDF.isEmpty else { return }
        undoStacksByPDF.removeAll()
        redoStacksByPDF.removeAll()
        historyRevision &+= 1
    }

    private func removeHistory(forPath item: URL, in rootURL: URL) {
        guard let relative = NoteNavigationStore.relativePath(item, in: rootURL) else { return }
        let prefix = relative + "/"
        let oldUndoCount = undoStacksByPDF.count
        let oldRedoCount = redoStacksByPDF.count
        undoStacksByPDF = undoStacksByPDF.filter { key, _ in key != relative && !key.hasPrefix(prefix) }
        redoStacksByPDF = redoStacksByPDF.filter { key, _ in key != relative && !key.hasPrefix(prefix) }
        if undoStacksByPDF.count != oldUndoCount || redoStacksByPDF.count != oldRedoCount {
            historyRevision &+= 1
        }
    }

    private func rebaseHistory(old: URL, new: URL, in rootURL: URL) {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        var changed = false
        func rebaseMap(_ map: inout [String: [AnnotationMutation]]) {
            var moved: [(String, [AnnotationMutation])] = []
            for (key, entries) in map {
                let absolute = rootURL.appendingPathComponent(key).standardizedFileURL
                guard let rebased = mutation.rebased(absolute),
                      let newKey = NoteNavigationStore.relativePath(rebased, in: rootURL) else { continue }
                moved.append((newKey, entries.map { $0.rebasing(pdfKey: newKey) }))
            }
            guard !moved.isEmpty else { return }
            changed = true
            let oldRel = NoteNavigationStore.relativePath(old, in: rootURL)
            let newRel = NoteNavigationStore.relativePath(new, in: rootURL)
            if let oldRel {
                map = map.filter { key, _ in key != oldRel && !key.hasPrefix(oldRel + "/") }
            }
            if let newRel {
                map = map.filter { key, _ in key != newRel && !key.hasPrefix(newRel + "/") }
            }
            for (key, entries) in moved {
                map[key] = entries
            }
        }
        rebaseMap(&undoStacksByPDF)
        rebaseMap(&redoStacksByPDF)
        if changed {
            historyRevision &+= 1
        }
    }

    func exportMarkdown(for pdf: URL, in root: URL, chinese: Bool) -> String {
        exportMarkdown(for: pdf, in: root, language: chinese ? .simplifiedChinese : .english)
    }

    func exportMarkdown(for pdf: URL, in root: URL, language: AppLanguage) -> String {
        let items = annotations(for: pdf, in: root)
        let title = pdf.deletingPathExtension().lastPathComponent
        let headingSuffix = language.localized(en: "Highlights", zh: "批注汇总", ja: "ハイライト一覧")
        var bodyLines: [String] = [
            "# \(title) · \(headingSuffix)",
            ""
        ]
        var refDefs: [String] = []
        for (index, item) in items.enumerated() {
            let refID = "pdf-\(index + 1)"
            let normalizedQuote = item.quote
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let quoteLine = normalizedQuote.isEmpty
                ? ""
                : normalizedQuote
                    .components(separatedBy: "\n")
                    .map { "> \($0)" }
                    .joined(separator: "\n")
            if let destination = PDFCitationReferenceComposer.destination(
                for: pdf,
                page: item.page,
                root: root,
                anchor: item.anchor
            ) {
                refDefs.append("[\(refID)]: \(destination)")
                if !quoteLine.isEmpty {
                    bodyLines.append("\(quoteLine) [p.\(item.page)][\(refID)]")
                } else {
                    bodyLines.append("- [p.\(item.page)][\(refID)]")
                }
            } else if !quoteLine.isEmpty {
                bodyLines.append(quoteLine)
            }
            if !item.note.isEmpty {
                bodyLines.append("")
                bodyLines.append(item.note)
            }
            bodyLines.append("")
        }
        if !refDefs.isEmpty {
            bodyLines.append(contentsOf: refDefs)
            bodyLines.append("")
        }
        return bodyLines.joined(separator: "\n")
    }

    private func scheduleSave(for root: URL?) {
        guard let root else { return }
        if loadTask != nil {
            // Defer disk persistence until async load merges existing sidecar entries;
            // writing early would overwrite persisted annotations with only in-flight edits.
            hasInFlightMutationDuringLoad = true
            return
        }
        let rootURL = root.standardizedFileURL
        let snapshot = annotationsByPDF
        let fileURL = Self.storeURL(for: rootURL)
        let previousSave = saveTask
        previousSave?.cancel()
        saveTask = Task.detached(priority: .utility) {
            if let previousSave {
                _ = await previousSave.value
            }
            guard !Task.isCancelled else { return }
            do {
                let dir = fileURL.deletingLastPathComponent()
                guard case .success(let validatedDir) = LeafspanPathSecurity.validateContainedURL(
                    dir,
                    in: rootURL,
                    allowSymlinks: false
                ) else {
                    return
                }
                guard !Task.isCancelled else { return }
                try FileManager.default.createDirectory(at: validatedDir, withIntermediateDirectories: true)
                guard !Task.isCancelled else { return }
                guard case .success(let validatedFile) = LeafspanPathSecurity.validateContainedURL(
                    fileURL,
                    in: rootURL,
                    allowSymlinks: false
                ) else {
                    return
                }
                let envelope = StorageEnvelope(version: 1, annotations: snapshot)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(envelope)
                guard !Task.isCancelled else { return }
                try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: validatedFile)
            } catch {
                // Non-fatal: annotations remain in memory for the current session.
            }
        }
    }

    nonisolated private static func readAnnotationsFromDisk(in root: URL) -> [String: [PDFStudyAnnotation]] {
        let fileURL = storeURL(for: root)
        guard case .success(let validatedURL) = LeafspanPathSecurity.validateContainedURL(
            fileURL,
            in: root,
            allowSymlinks: false
        ) else {
            return [:]
        }
        guard !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: validatedURL),
              !WorkspaceFiles.isDataless(validatedURL),
              FileManager.default.fileExists(atPath: validatedURL.path) else {
            return [:]
        }
        var info = Darwin.stat()
        guard validatedURL.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            return [:]
        }
        guard let data = try? LeafspanCoordinatedFileIO.coordinatedRead(from: validatedURL),
              case .success(let decoded) = LeafspanTextEncodingPolicy.decode(data),
              let utf8Data = decoded.textNormalizedLF.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(StorageEnvelope.self, from: utf8Data) else {
            return [:]
        }
        return envelope.annotations
    }

    nonisolated private static func applyRemovePath(
        _ item: URL,
        in rootURL: URL,
        to map: inout [String: [PDFStudyAnnotation]]
    ) -> Bool {
        guard let relative = NoteNavigationStore.relativePath(item, in: rootURL) else { return false }
        let prefix = relative + "/"
        let oldCount = map.count
        map = map.filter { key, _ in
            key != relative && !key.hasPrefix(prefix)
        }
        return map.count != oldCount
    }

    nonisolated private static func applyReplacePath(
        _ old: URL,
        with new: URL,
        in rootURL: URL,
        to map: inout [String: [PDFStudyAnnotation]]
    ) -> Bool {
        let mutation = WorkspacePathMutation(oldURL: old, newURL: new)
        var moved: [(String, [PDFStudyAnnotation])] = []
        for (key, annotations) in map {
            let absolute = rootURL.appendingPathComponent(key).standardizedFileURL
            guard let rebased = mutation.rebased(absolute),
                  let newKey = NoteNavigationStore.relativePath(rebased, in: rootURL) else { continue }
            let rewritten = annotations.map {
                PDFStudyAnnotation(
                    id: $0.id,
                    pdfKey: newKey,
                    page: $0.page,
                    quote: $0.quote,
                    note: $0.note,
                    color: $0.color,
                    anchor: $0.anchor,
                    createdAt: $0.createdAt,
                    kind: $0.kind
                )
            }
            moved.append((newKey, rewritten))
        }
        guard !moved.isEmpty else { return false }

        let oldRelative = NoteNavigationStore.relativePath(old, in: rootURL)
        let newRelative = NoteNavigationStore.relativePath(new, in: rootURL)
        if let oldRelative {
            map = map.filter { key, _ in
                key != oldRelative && !key.hasPrefix(oldRelative + "/")
            }
        }
        if let newRelative {
            map = map.filter { key, _ in
                key != newRelative && !key.hasPrefix(newRelative + "/")
            }
        }
        for (key, annotations) in moved {
            map[key] = annotations
        }
        return true
    }

    nonisolated private static func mergeLoadedAnnotations(
        _ decoded: [String: [PDFStudyAnnotation]],
        withCurrent current: [String: [PDFStudyAnnotation]],
        deletedIDs: Set<UUID>,
        pathMutations: [PendingPathMutation]
    ) -> [String: [PDFStudyAnnotation]] {
        var merged = decoded
        for mutation in pathMutations {
            switch mutation {
            case .remove(let item, let rootURL):
                _ = applyRemovePath(item, in: rootURL, to: &merged)
            case .replace(let old, let new, let rootURL):
                _ = applyReplacePath(old, with: new, in: rootURL, to: &merged)
            }
        }
        if !deletedIDs.isEmpty {
            for (key, items) in merged {
                let remaining = items.filter { !deletedIDs.contains($0.id) }
                if remaining.isEmpty {
                    merged.removeValue(forKey: key)
                } else if remaining.count != items.count {
                    merged[key] = remaining
                }
            }
        }
        for (key, localItems) in current {
            var items = merged[key] ?? []
            for local in localItems {
                if let idx = items.firstIndex(where: { $0.id == local.id }) {
                    items[idx] = local
                } else {
                    items.append(local)
                }
            }
            if items.isEmpty {
                merged.removeValue(forKey: key)
            } else {
                merged[key] = items
            }
        }
        return merged
    }
}

/// Composes clean Reference-style Markdown PDF citations (`[p.12][pdf-1]` in body,
/// `[pdf-1]: /path.pdf#page=12&sel=...` at document bottom), compacts verbose PDF
/// links for Read-mode micro-badge rendering, and extracts cited PDF regions for
/// bidirectional PDF -> Note navigation.
enum PDFCitationReferenceComposer {
    static func destination(
        for pdf: URL,
        page: Int,
        root: URL,
        anchor: PDFSourceAnchor? = nil
    ) -> String? {
        guard let full = PDFPageReference.markdown(for: pdf, page: page, root: root, anchor: anchor),
              let openParen = full.lastIndex(of: "("),
              full.hasSuffix(")") else { return nil }
        let start = full.index(after: openParen)
        let end = full.index(before: full.endIndex)
        guard start < end else { return nil }
        return String(full[start..<end])
    }

    /// Find the next unused `pdf-N` reference identifier in a Markdown document.
    static func nextReferenceID(in markdown: String) -> String {
        let pattern = #"\[pdf-(\d+)\]:"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "pdf-1" }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        var maxIndex = 0
        for match in matches where match.numberOfRanges > 1 {
            let numStr = ns.substring(with: match.range(at: 1))
            if let num = Int(numStr), num > maxIndex {
                maxIndex = num
            }
        }
        return "pdf-\(maxIndex + 1)"
    }

    /// Insert a clean Reference-style citation at the end of `markdown` (body gets
    /// `> quote [p.12][pdf-N]`, bottom gets `[pdf-N]: /encoded/path.pdf#page=12&sel=...`).
    static func appendingReferenceCitation(
        quote: String?,
        commentary: String? = nil,
        destination: String,
        page: Int,
        to markdown: String
    ) -> String {
        let refID = nextReferenceID(in: markdown)
        let inlineTag = "[p.\(page)][\(refID)]"
        let defLine = "[\(refID)]: \(destination)"

        var blockParts: [String] = []
        if let rawQuote = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !rawQuote.isEmpty {
            let normalized = rawQuote
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            var quoted = lines.map { "> \($0)" }
            if !quoted.isEmpty {
                quoted[quoted.count - 1] += " \(inlineTag)"
            }
            blockParts.append(quoted.joined(separator: "\n"))
        } else {
            blockParts.append(inlineTag)
        }
        if let rawNote = commentary?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNote.isEmpty {
            blockParts.append(rawNote)
        }
        let bodyAddition = blockParts.joined(separator: "\n\n")

        // Keep reference definitions grouped at the very bottom of the document.
        let normalizedMarkdown = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let existingLines = normalizedMarkdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var splitIndex = existingLines.count
        while splitIndex > 0 {
            let trimmed = existingLines[splitIndex - 1].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.range(of: #"^\[pdf-\d+\]:\s+\S+"#, options: .regularExpression) != nil {
                splitIndex -= 1
            } else {
                break
            }
        }

        let bodySlice = existingLines[0..<splitIndex].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trailingDefs = existingLines[splitIndex..<existingLines.count]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var allDefs = trailingDefs
        allDefs.append(defLine)

        if bodySlice.isEmpty {
            return "\(bodyAddition)\n\n\(allDefs.joined(separator: "\n"))\n"
        }
        return "\(bodySlice)\n\n\(bodyAddition)\n\n\(allDefs.joined(separator: "\n"))\n"
    }

    /// Compact verbose inline PDF links (`[Book.pdf · p. 12](/path.pdf#page=12...)`)
    /// and reference-style PDF links (`[p.12][pdf-1]`) into sleek typographic micro-badges
    /// (`[↗ p.12](...)`), and fold detached citation-above-quote lines onto the end of their
    /// blockquote so every citation visually anchors to its quoted passage in Read mode.
    private static func shortPDFSourceName(from destination: String) -> String? {
        let pathPart = destination.split(separator: "#", maxSplits: 1).first.map(String.init) ?? destination
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        let fileName = (decoded as NSString).lastPathComponent
        guard !fileName.isEmpty else { return nil }
        let stem = (fileName as NSString).deletingPathExtension
        let clean = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if clean.count <= 22 {
            return clean
        }
        return String(clean.prefix(21)) + "…"
    }

    static func compactPDFLinksForPreview(in markdown: String) -> String {
        let defs = referenceDefinitions(in: markdown)
        let compactedInline = compactInlinePDFLinks(in: markdown)
        let compactedRefs = compactReferencePDFLinks(in: compactedInline, definitions: defs)
        return foldDetachedCitationBadges(in: compactedRefs)
    }

    private static func compactInlinePDFLinks(in markdown: String) -> String {
        let inlinePattern = #"\[[^\]\n]*?\.pdf(?:\s*·\s*|\s+)p\.\s*(\d+)\]\(([^)\n]+\.pdf#[^)\n]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: inlinePattern, options: [.caseInsensitive]) else {
            return markdown
        }
        var output = markdown
        let ns = output as NSString
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() where match.numberOfRanges > 2 {
            let page = ns.substring(with: match.range(at: 1))
            let dest = ns.substring(with: match.range(at: 2))
            let label: String
            if let source = shortPDFSourceName(from: dest) {
                label = "[↗ \(source) · p.\(page)](\(dest))"
            } else {
                label = "[↗ p.\(page)](\(dest))"
            }
            if let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: label)
            }
        }
        return output
    }

    private static func compactReferencePDFLinks(
        in markdown: String,
        definitions: [String: String]
    ) -> String {
        let refPattern = #"\[p\.(\d+)\]\[(pdf-\d+)\]"#
        guard let regex = try? NSRegularExpression(pattern: refPattern, options: [.caseInsensitive]) else {
            return markdown
        }
        var output = markdown
        let ns = output as NSString
        let matches = regex.matches(in: output, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() where match.numberOfRanges > 2 {
            let page = ns.substring(with: match.range(at: 1))
            let refID = ns.substring(with: match.range(at: 2))
            let label: String
            if let dest = definitions[refID.lowercased()], let source = shortPDFSourceName(from: dest) {
                label = "[↗ \(source) · p.\(page)][\(refID)]"
            } else {
                label = "[↗ p.\(page)][\(refID)]"
            }
            if let swiftRange = Range(match.range, in: output) {
                output.replaceSubrange(swiftRange, with: label)
            }
        }
        return output
    }

    /// Fold detached standalone `[↗ ...p.N](...)` or `[↗ ...p.N][pdf-i]` lines that sit
    /// directly above a blockquote (`> ...`) or immediately above a single note line
    /// so the citation badge sits inline at the end of its paragraph instead of floating.
    private static func foldDetachedCitationBadges(in markdown: String) -> String {
        let standaloneBadgeRegex = try? NSRegularExpression(
            pattern: #"^\s*(\[↗ [^\]\n]*p\.\d+\](?:\([^)\n]+\)|\[[^\]\n]+\]))\s*$"#
        )
        let normalizedMarkdown = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalizedMarkdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var merged: [String] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let nsLine = line as NSString
            if let regex = standaloneBadgeRegex,
               let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)),
               match.numberOfRanges > 1,
               let folded = foldDetachedBadge(
                   nsLine.substring(with: match.range(at: 1)),
                   from: i,
                   in: lines
               ) {
                merged.append(contentsOf: folded.lines)
                i = folded.nextIndex
                continue
            }
            merged.append(line)
            i += 1
        }
        return merged.joined(separator: "\n")
    }

    private static func foldDetachedBadge(
        _ badge: String,
        from index: Int,
        in lines: [String]
    ) -> (lines: [String], nextIndex: Int)? {
        var nextIdx = index + 1
        var skippedBlank = false
        if nextIdx < lines.count && lines[nextIdx].trimmingCharacters(in: .whitespaces).isEmpty {
            nextIdx += 1
            skippedBlank = true
        }
        if nextIdx < lines.count && lines[nextIdx].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            var quoteEnd = nextIdx
            while quoteEnd + 1 < lines.count
                    && lines[quoteEnd + 1].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                quoteEnd += 1
            }
            var foldedLines = Array(lines[nextIdx..<quoteEnd])
            foldedLines.append("\(lines[quoteEnd])  \(badge)")
            return (foldedLines, quoteEnd + 1)
        }
        guard !skippedBlank, index + 1 < lines.count else { return nil }
        let nextTrimmed = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard !nextTrimmed.isEmpty,
              !nextTrimmed.hasPrefix("#"),
              !nextTrimmed.hasPrefix("```"),
              !nextTrimmed.hasPrefix("[") else {
            return nil
        }
        return (["\(lines[index + 1])  \(badge)"], index + 2)
    }

    /// Parse all `[ref]: /path.pdf#...` reference definitions in a Markdown string.
    static func referenceDefinitions(in markdown: String) -> [String: String] {
        let pattern = #"^\s*\[([^\]]+)\]:\s*(?:<([^>\n]+)>|(\S+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else {
            return [:]
        }
        let ns = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: ns.length))
        var defs: [String: String] = [:]
        for match in matches where match.numberOfRanges >= 4 {
            let key = ns.substring(with: match.range(at: 1)).lowercased()
            let angleRange = match.range(at: 2)
            let bareRange = match.range(at: 3)
            let dest: String
            if angleRange.location != NSNotFound {
                dest = ns.substring(with: angleRange)
            } else if bareRange.location != NSNotFound {
                dest = ns.substring(with: bareRange)
            } else {
                continue
            }
            defs[key] = dest
        }
        return defs
    }

    /// Extract all anchored regions of `pdf` referenced by workspace backlink notes
    /// (supporting both inline links and Reference-style definitions) for Phase 3
    /// bidirectional PDF -> Note jump.
    static func extractCitedRegions(
        for pdf: URL,
        in root: URL,
        backlinks: [NoteBacklink]
    ) -> [PDFCitedRegion] {
        let canonicalPDF = pdf.standardizedFileURL.resolvingSymlinksInPath()
        var regions: [PDFCitedRegion] = []
        var seen: Set<String> = []

        let refUseRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]\[([^\]]+)\]"#)

        for backlink in backlinks {
            guard !Task.isCancelled else { return [] }
            guard let content = WorkspaceFiles.readDecodedMarkdownSync(at: backlink.source)?.textNormalizedLF else { continue }
            let defs = referenceDefinitions(in: content)
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var activeFence: LeafspanPreviewCodeFence?
            for (lineIndex, line) in lines.enumerated() {
                if let fence = activeFence {
                    if fence.isClosed(by: line) { activeFence = nil }
                    continue
                }
                if let opening = LeafspanPreviewCodeFence.parse(line) {
                    activeFence = opening
                    continue
                }
                var destinations = LeafspanPDFCitedRegionScanner.inlineMarkdownLinks(in: line)
                    .map(\.destination)
                    .filter(LeafspanPDFCitedRegionScanner.destinationContainsPDFFragment)
                if let refUseRegex, !defs.isEmpty {
                    let nsLine = line as NSString
                    let fullRange = NSRange(location: 0, length: nsLine.length)
                    for m in refUseRegex.matches(in: line, range: fullRange) where m.numberOfRanges > 1 {
                        let refKey = nsLine.substring(with: m.range(at: 1)).lowercased()
                        if let dest = defs[refKey],
                           LeafspanPDFCitedRegionScanner.destinationContainsPDFFragment(dest) {
                            destinations.append(dest)
                        }
                    }
                }
                for dest in destinations {
                    guard let url = parsePDFDestinationURL(dest),
                          let resolved = WorkspaceFiles.resolve(url, from: backlink.source, in: root),
                          resolved.standardizedFileURL.resolvingSymlinksInPath() == canonicalPDF,
                          let anchor = PDFPageReference.anchor(from: url) else { continue }
                    let regionID = "\(backlink.source.path):\(lineIndex):\(anchor.fragment)"
                    guard seen.insert(regionID).inserted else { continue }
                    regions.append(PDFCitedRegion(
                        id: regionID,
                        sourceNote: backlink.source.standardizedFileURL,
                        sourceTitle: backlink.title,
                        lineIndex: lineIndex,
                        anchor: anchor,
                        excerpt: citedRegionExcerpt(fromLine: line)
                    ))
                }
            }
        }
        return regions
    }

    static func citedRegionExcerpt(fromLine line: String) -> String {
        LeafspanPDFCitedRegionScanner.citedRegionExcerpt(fromLine: line)
    }

    static func parsePDFDestinationURL(_ rawDestination: String) -> URL? {
        LeafspanPDFCitedRegionScanner.parsePDFDestinationURL(rawDestination)
    }
}
