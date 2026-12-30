import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

@MainActor
final class IPadPDFPendingFlushCoordinator {
    static let shared = IPadPDFPendingFlushCoordinator()

    private var tasksByPath: [String: [UUID: Task<Void, Never>]] = [:]

    func track(_ task: Task<Void, Never>, for url: URL) {
        let pathKey = url.standardizedFileURL.path
        let token = UUID()
        tasksByPath[pathKey, default: [:]][token] = task
        Task { @MainActor [weak self] in
            await task.value
            self?.tasksByPath[pathKey]?[token] = nil
            if self?.tasksByPath[pathKey]?.isEmpty == true {
                self?.tasksByPath.removeValue(forKey: pathKey)
            }
        }
    }

    func waitForPendingFlushes(at url: URL) async {
        let pathKey = url.standardizedFileURL.path
        while let pending = tasksByPath[pathKey], !pending.isEmpty {
            for (token, task) in pending {
                await task.value
                tasksByPath[pathKey]?[token] = nil
            }
            if tasksByPath[pathKey]?.isEmpty == true {
                tasksByPath.removeValue(forKey: pathKey)
            }
        }
    }
}

@MainActor
final class IPadPDFAnnotationSession: ObservableObject {
    @Published var highlights: [IPadPDFHighlightItem] = []
    @Published var citedRegions: [LeafspanPDFCitedRegion] = []
    @Published var citedPageCounts: [Int: Int] = [:]
    @Published var citedRegionsRevision: UInt64 = 0
    @Published var selectedAnnotation: IPadSelectedPDFAnnotation?
    @Published var selectionRevision: UInt64 = 0
    @Published var undoStack: [IPadPDFAnnotationUndoEntry] = []
    @Published var redoStack: [IPadPDFAnnotationUndoEntry] = []
    @Published var statusMessage: String?
    @Published var saveErrorMessage: String?
    private(set) var hasPendingSave = false

    private var statusTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var saveGeneration: UInt64 = 0
    private var pendingSaveTargetURL: URL?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func reset(highlights: [IPadPDFHighlightItem]) {
        saveTask?.cancel()
        saveTask = nil
        saveGeneration &+= 1
        self.hasPendingSave = false
        self.pendingSaveTargetURL = nil
        self.highlights = highlights
        self.citedRegions = []
        self.citedPageCounts = [:]
        self.citedRegionsRevision &+= 1
        self.selectedAnnotation = nil
        self.selectionRevision &+= 1
        self.undoStack = []
        self.redoStack = []
        self.saveErrorMessage = nil
    }

    func invalidateForPageMutation() {
        undoStack.removeAll()
        redoStack.removeAll()
        if selectedAnnotation != nil {
            selectedAnnotation = nil
            selectionRevision &+= 1
        }
    }

    func cancelTasks() {
        statusTask?.cancel()
        statusTask = nil
    }

    func discardPendingSave() {
        saveTask?.cancel()
        saveTask = nil
        saveGeneration &+= 1
        hasPendingSave = false
        pendingSaveTargetURL = nil
    }

    @discardableResult
    func rebasePendingSave(from oldRoot: URL, to newRoot: URL) -> URL? {
        guard hasPendingSave,
              let currentTarget = pendingSaveTargetURL,
              LeafspanWorkspacePathUtilities.isSameOrDescendant(currentTarget, of: oldRoot),
              let rebased = LeafspanWorkspacePathUtilities.rebasedURL(for: currentTarget, oldRoot: oldRoot, newRoot: newRoot) else {
            return nil
        }
        saveTask?.cancel()
        saveTask = nil
        saveGeneration &+= 1
        pendingSaveTargetURL = rebased
        return rebased
    }

    func scheduleSave(
        _ doc: PDFDocument,
        to targetURL: URL,
        debounceMilliseconds: Int = 300,
        persist: @escaping @Sendable (PDFDocument, URL) async -> Bool = { await IPadPDFDocumentHelpers.persistPDFDocument($0, to: $1) },
        onMilestone: @escaping @MainActor () -> Void = { AppReviewPromptPolicy.shared.recordPositiveMilestone() }
    ) {
        performSave(
            doc,
            to: targetURL,
            debounceMilliseconds: debounceMilliseconds,
            persist: persist,
            onMilestone: onMilestone
        )
    }

    func flushPendingSave(
        _ doc: PDFDocument?,
        to targetURL: URL,
        persist: @escaping @Sendable (PDFDocument, URL) async -> Bool = { await IPadPDFDocumentHelpers.persistPDFDocument($0, to: $1) },
        onCompletion: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard hasPendingSave, let doc else { return }
        if let pendingSaveTargetURL,
           pendingSaveTargetURL.standardizedFileURL.path != targetURL.standardizedFileURL.path {
            return
        }
        performSave(
            doc,
            to: targetURL,
            debounceMilliseconds: 0,
            persistOnDeallocation: true,
            persist: persist,
            onMilestone: nil,
            onCompletion: onCompletion
        )
    }

    private func performSave(
        _ doc: PDFDocument,
        to targetURL: URL,
        debounceMilliseconds: Int,
        persistOnDeallocation: Bool = false,
        persist: @escaping @Sendable (PDFDocument, URL) async -> Bool,
        onMilestone: (@MainActor () -> Void)?,
        onCompletion: (@MainActor (Bool) -> Void)? = nil
    ) {
        saveTask?.cancel()
        saveGeneration &+= 1
        let generation = saveGeneration
        let normalizedURL = targetURL.standardizedFileURL
        if persistOnDeallocation {
            // Clear pending flags synchronously so duplicate same-turn flushes
            // (e.g. onDisappear + scenePhase change) do not launch duplicate persists.
            hasPendingSave = false
            pendingSaveTargetURL = nil
        } else {
            hasPendingSave = true
            pendingSaveTargetURL = normalizedURL
        }
        let task = Task { @MainActor [weak self] in
            if debounceMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMilliseconds))
                guard !Task.isCancelled, let self, self.saveGeneration == generation else { return }
            } else if !persistOnDeallocation {
                guard !Task.isCancelled, let self, self.saveGeneration == generation else { return }
            }
            if !persistOnDeallocation, let self, self.saveGeneration == generation {
                self.hasPendingSave = false
            }
            let ok = await persist(doc, normalizedURL)
            guard let self, self.saveGeneration == generation else { return }
            if ok {
                self.pendingSaveTargetURL = nil
                self.saveErrorMessage = nil
                onMilestone?()
            } else {
                self.hasPendingSave = true
                self.pendingSaveTargetURL = normalizedURL
                self.saveErrorMessage = String(localized: "Could not write PDF annotations to disk.")
            }
            onCompletion?(ok)
        }
        saveTask = task
        if debounceMilliseconds == 0 {
            IPadPDFPendingFlushCoordinator.shared.track(task, for: normalizedURL)
        }
    }

    func pushUndo(_ entry: IPadPDFAnnotationUndoEntry) {
        undoStack.append(entry)
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
        redoStack.removeAll()
    }

    func undo(in doc: PDFDocument, onSave: (PDFDocument) -> Void) {
        guard let last = undoStack.popLast() else { return }
        let inverse = IPadPDFDocumentHelpers.applyUndoEntry(last, selectedAnnotation: &selectedAnnotation)
        selectionRevision &+= 1
        redoStack.append(inverse)
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Undone"))
    }

    func redo(in doc: PDFDocument, onSave: (PDFDocument) -> Void) {
        guard let last = redoStack.popLast() else { return }
        let inverse = IPadPDFDocumentHelpers.applyUndoEntry(last, selectedAnnotation: &selectedAnnotation)
        selectionRevision &+= 1
        undoStack.append(inverse)
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Redo"))
    }

    func changeColor(
        for active: IPadSelectedPDFAnnotation,
        to swatchColor: UIColor,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        let isInk = active.annotation.type == "Ink"
        let oldColor = active.annotation.color
        let targetColor = (isInk && oldColor.cgColor.alpha < 0.7)
            ? swatchColor.withAlphaComponent(0.35)
            : swatchColor
        active.annotation.color = targetColor
        selectionRevision &+= 1
        pushUndo(.colorChanged(page: active.page, annotation: active.annotation, oldColor: oldColor, newColor: targetColor))
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Highlight color updated"))
    }

    func changeWidth(
        for active: IPadSelectedPDFAnnotation,
        to width: CGFloat,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        let oldW = active.annotation.border?.lineWidth ?? 2.5
        let border = active.annotation.border ?? PDFBorder()
        border.lineWidth = width
        active.annotation.border = border
        selectionRevision &+= 1
        pushUndo(.borderWidthChanged(page: active.page, annotation: active.annotation, oldWidth: oldW, newWidth: width))
        onSave(doc)
    }

    func removeAnnotation(
        page: PDFPage,
        annotation: PDFAnnotation,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        page.removeAnnotation(annotation)
        pushUndo(.removed([(page, annotation)]))
        if selectedAnnotation?.annotation === annotation {
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedAnnotation = nil
            }
        }
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(String(localized: "Markup removed"))
    }

    func saveNoteDraft(
        _ draft: IPadPDFNoteDraft,
        text: String,
        in doc: PDFDocument,
        onSave: (PDFDocument) -> Void
    ) {
        guard let result = IPadPDFDocumentHelpers.applyNoteDraft(
            draft,
            text: text,
            selectedAnnotation: &selectedAnnotation
        ) else { return }
        pushUndo(result.undoEntry)
        highlights = IPadPDFHighlightItem.extract(from: doc)
        onSave(doc)
        showStatus(result.statusMessage)
    }

    func clearInk(onPage currentPage: Int, in doc: PDFDocument, onSave: (PDFDocument) -> Void) {
        let removed = IPadPDFDocumentHelpers.clearInk(onPage: currentPage, in: doc)
        guard !removed.isEmpty else {
            showStatus(String(localized: "No ink on this page"))
            return
        }
        pushUndo(.removed(removed))
        onSave(doc)
        showStatus(String(localized: "Cleared page ink"))
    }

    func showStatus(_ message: String) {
        statusTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            statusMessage = message
        }
        statusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                if statusMessage == message {
                    statusMessage = nil
                }
            }
        }
    }
}

@MainActor
final class IPadPDFSearchSession: ObservableObject {
    @Published var query = ""
    @Published var hits: [IPadPDFSearchHit] = []
    private var searchTask: Task<Void, Never>?

    func reset() {
        searchTask?.cancel()
        searchTask = nil
        query = ""
        hits = []
    }

    func cancel() {
        searchTask?.cancel()
        searchTask = nil
    }

    func runSearch(in doc: PDFDocument, query rawQuery: String) {
        searchTask?.cancel()
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hits = []
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { () -> [IPadPDFSearchHit] in
                IPadPDFDocumentHelpers.search(in: doc, query: trimmed)
            }
            let results = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            hits = results
        }
    }
}

enum IPadPDFStudyNoteTarget: Equatable {
    case markdown(URL)
    case handwritten(URL)
    case needsCreate

    static func resolve(
        currentURL: URL?,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> IPadPDFStudyNoteTarget {
        guard let currentURL, fileExists(currentURL.path) else {
            return .needsCreate
        }
        if currentURL.pathExtension.lowercased() == "leafnote" {
            return .handwritten(currentURL)
        }
        return .markdown(currentURL)
    }
}

struct IPadPDFDocumentLocationModifier: ViewModifier {
    let url: URL
    let scenePhase: ScenePhase
    @Binding var loadedDocumentURL: URL?
    @Binding var suppressDisappearSave: Bool
    @Binding var pagePersistTask: Task<Void, Never>?
    let document: PDFDocument?
    let annotations: IPadPDFAnnotationSession
    let onFlushPagePersist: () -> Void
    let onDidRestore: (URL) -> Void

    func body(content: Content) -> some View {
        content
            .onDisappear {
                if !suppressDisappearSave {
                    onFlushPagePersist()
                    annotations.flushPendingSave(document, to: loadedDocumentURL ?? url)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if (phase == .background || phase == .inactive), !suppressDisappearSave {
                    onFlushPagePersist()
                    annotations.flushPendingSave(document, to: loadedDocumentURL ?? url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentFlushPendingEdits)) { notification in
                let targetURL = loadedDocumentURL ?? url
                let flush = IPadDocumentLocationChange.matchesFlushNotification(notification, documentURL: targetURL)
                guard flush.matches, !flush.isRelocation, !suppressDisappearSave else {
                    return
                }
                onFlushPagePersist()
                annotations.flushPendingSave(document, to: targetURL)
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentLocationDidChange)) { notification in
                let activeURL = loadedDocumentURL ?? url
                guard let change = IPadDocumentLocationChange.match(from: notification, documentURL: activeURL) else {
                    return
                }
                pagePersistTask?.cancel()
                pagePersistTask = nil
                Self.handleLocationDidChange(
                    change,
                    document: document,
                    annotations: annotations,
                    currentLoadedDocumentURL: { loadedDocumentURL },
                    setLoadedDocumentURL: { loadedDocumentURL = $0 },
                    setSuppressDisappearSave: { suppressDisappearSave = $0 }
                )
            }
            .onReceive(NotificationCenter.default.publisher(for: .leafspanDocumentDidRestore)) { notification in
                guard let restoredURL = notification.object as? URL,
                      restoredURL.standardizedFileURL.path == url.standardizedFileURL.path else {
                    return
                }
                onDidRestore(restoredURL)
            }
    }

    @MainActor
    static func handleLocationDidChange(
        _ change: IPadDocumentLocationChange,
        document: PDFDocument?,
        annotations: IPadPDFAnnotationSession,
        persist: @escaping @Sendable (PDFDocument, URL) async -> Bool = { await IPadPDFDocumentHelpers.persistPDFDocument($0, to: $1) },
        currentLoadedDocumentURL: @escaping @MainActor () -> URL?,
        setLoadedDocumentURL: @MainActor (URL?) -> Void,
        setSuppressDisappearSave: @escaping @MainActor (Bool) -> Void
    ) {
        if let rebased = change.rebasedURL {
            setLoadedDocumentURL(rebased)
            _ = annotations.rebasePendingSave(from: change.oldURL, to: change.newURL ?? rebased)
            setSuppressDisappearSave(true)
            annotations.flushPendingSave(document, to: rebased, persist: persist) { succeeded in
                if !succeeded,
                   currentLoadedDocumentURL()?.standardizedFileURL.path == rebased.standardizedFileURL.path {
                    setSuppressDisappearSave(false)
                }
            }
        } else {
            setSuppressDisappearSave(true)
            annotations.discardPendingSave()
        }
    }
}
