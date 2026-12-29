import Foundation
import LeafspanShared
import UIKit

/// Consistency-guarded snapshot undo history for programmatic Markdown transforms
/// (quick-insert snippets, rich block edits, table editor saves, dropped citations)
/// when no `UITextView` undo manager owns the edit or when the edit spans segments.
struct IPadMarkdownUndoHistory: Equatable {
    struct Entry: Equatable {
        let before: String
        let after: String
        let prefersDocumentUndo: Bool

        init(before: String, after: String, prefersDocumentUndo: Bool = false) {
            self.before = before
            self.after = after
            self.prefersDocumentUndo = prefersDocumentUndo
        }
    }

    private(set) var undoStack: [Entry] = []
    private(set) var redoStack: [Entry] = []

    func canUndo(for current: String) -> Bool {
        undoStack.last?.after == current
    }

    func canRedo(for current: String) -> Bool {
        redoStack.last?.before == current
    }

    func shouldPreferDocumentUndo(for current: String) -> Bool {
        guard let entry = undoStack.last, entry.after == current else { return false }
        return entry.prefersDocumentUndo
    }

    func shouldPreferDocumentRedo(for current: String) -> Bool {
        guard let entry = redoStack.last, entry.before == current else { return false }
        return entry.prefersDocumentUndo
    }

    mutating func push(before: String, after: String, prefersDocumentUndo: Bool = false) {
        guard before != after else { return }
        if undoStack.last?.after != before {
            undoStack.removeAll()
        }
        undoStack.append(Entry(before: before, after: after, prefersDocumentUndo: prefersDocumentUndo))
        if undoStack.count > 40 {
            undoStack.removeFirst(undoStack.count - 40)
        }
        redoStack.removeAll()
    }

    mutating func invalidateIfDiverged(current: String) {
        if let topUndo = undoStack.last, topUndo.after != current {
            undoStack.removeAll()
        }
        if let topRedo = redoStack.last, topRedo.before != current {
            redoStack.removeAll()
        }
    }

    mutating func popUndo(current: String) -> String? {
        guard let entry = undoStack.last, entry.after == current else {
            undoStack.removeAll()
            return nil
        }
        undoStack.removeLast()
        redoStack.append(entry)
        return entry.before
    }

    mutating func popRedo(current: String) -> String? {
        guard let entry = redoStack.last, entry.before == current else {
            redoStack.removeAll()
            return nil
        }
        redoStack.removeLast()
        undoStack.append(entry)
        return entry.after
    }

    mutating func reset() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

enum IPadMarkdownUndoRouteResult: Equatable {
    case applyDocumentDraft(String)
    case handledByEditorBridge
    case triggerSystemUndo
    case triggerSystemRedo
    case none
}

enum IPadMarkdownUndoRouter {
    static func performUndo(
        currentText: String,
        history: inout IPadMarkdownUndoHistory,
        undoEditorBridge: () -> Bool,
        allowsSystemUndoManager: Bool,
        systemCanUndo: Bool
    ) -> IPadMarkdownUndoRouteResult {
        if history.shouldPreferDocumentUndo(for: currentText),
           let prev = history.popUndo(current: currentText) {
            return .applyDocumentDraft(prev)
        }
        if undoEditorBridge() {
            return .handledByEditorBridge
        }
        if let prev = history.popUndo(current: currentText) {
            return .applyDocumentDraft(prev)
        }
        if allowsSystemUndoManager && systemCanUndo {
            return .triggerSystemUndo
        }
        return .none
    }

    static func performRedo(
        currentText: String,
        history: inout IPadMarkdownUndoHistory,
        redoEditorBridge: () -> Bool,
        allowsSystemUndoManager: Bool,
        systemCanRedo: Bool
    ) -> IPadMarkdownUndoRouteResult {
        if history.shouldPreferDocumentRedo(for: currentText),
           let next = history.popRedo(current: currentText) {
            return .applyDocumentDraft(next)
        }
        if redoEditorBridge() {
            return .handledByEditorBridge
        }
        if let next = history.popRedo(current: currentText) {
            return .applyDocumentDraft(next)
        }
        if allowsSystemUndoManager && systemCanRedo {
            return .triggerSystemRedo
        }
        return .none
    }

    @MainActor
    static func executeUndo(
        document: inout LeafspanMarkdownDocumentState,
        history: inout IPadMarkdownUndoHistory,
        editorBridge: IPadMarkdownEditorUndoBridge,
        allowsSystemUndoManager: Bool,
        undoManager: UndoManager?
    ) {
        let route = performUndo(
            currentText: document.draft,
            history: &history,
            undoEditorBridge: { editorBridge.undo() },
            allowsSystemUndoManager: allowsSystemUndoManager,
            systemCanUndo: undoManager?.canUndo == true
        )
        apply(route, to: &document, history: &history, undoManager: undoManager)
    }

    @MainActor
    static func executeRedo(
        document: inout LeafspanMarkdownDocumentState,
        history: inout IPadMarkdownUndoHistory,
        editorBridge: IPadMarkdownEditorUndoBridge,
        allowsSystemUndoManager: Bool,
        undoManager: UndoManager?
    ) {
        let route = performRedo(
            currentText: document.draft,
            history: &history,
            redoEditorBridge: { editorBridge.redo() },
            allowsSystemUndoManager: allowsSystemUndoManager,
            systemCanRedo: undoManager?.canRedo == true
        )
        apply(route, to: &document, history: &history, undoManager: undoManager)
    }

    @MainActor
    private static func apply(
        _ route: IPadMarkdownUndoRouteResult,
        to document: inout LeafspanMarkdownDocumentState,
        history: inout IPadMarkdownUndoHistory,
        undoManager: UndoManager?
    ) {
        switch route {
        case .applyDocumentDraft(let updated):
            document.updateDraft(updated)
        case .handledByEditorBridge:
            history.invalidateIfDiverged(current: document.draft)
        case .triggerSystemUndo:
            undoManager?.undo()
        case .triggerSystemRedo:
            undoManager?.redo()
        case .none:
            break
        }
    }
}

/// Bridges the active `UITextView.undoManager` into SwiftUI toolbar controls
/// without triggering state publication during view update passes.
@MainActor
final class IPadMarkdownEditorUndoBridge: ObservableObject {
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    private(set) var isSegmentedMode = false

    var hasAttachedTextView: Bool {
        activeTextView != nil
    }

    var hasActiveMarkedText: Bool {
        activeTextView?.markedTextRange != nil
    }

    private weak var activeTextView: UITextView?
    private weak var observedUndoManager: UndoManager?
    private var observers: [NSObjectProtocol] = []

    deinit {
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func attach(to textView: UITextView, isSegmented: Bool = false) {
        if activeTextView !== textView {
            activeTextView = textView
        }
        isSegmentedMode = isSegmented
        rebindUndoManager(textView.undoManager)
        refresh()
    }

    func scheduleAttach(to textView: UITextView, isSegmented: Bool = false) {
        if activeTextView !== textView {
            activeTextView = textView
        }
        isSegmentedMode = isSegmented
        rebindUndoManager(textView.undoManager)
        scheduleRefresh()
    }

    func scheduleDetach(ifMatching textView: UITextView) {
        guard activeTextView === textView else { return }
        activeTextView = nil
        isSegmentedMode = false
        rebindUndoManager(nil)
        scheduleRefresh()
    }

    func scheduleRefresh(for textView: UITextView? = nil, isSegmented: Bool? = nil) {
        if let textView {
            guard activeTextView == nil || activeTextView === textView || textView.isFirstResponder else {
                return
            }
            if activeTextView !== textView {
                activeTextView = textView
            }
            if let isSegmented {
                isSegmentedMode = isSegmented
            }
            rebindUndoManager(textView.undoManager)
        } else if let isSegmented {
            isSegmentedMode = isSegmented
        }
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }

    func refresh() {
        let um = activeTextView?.undoManager
        let nextUndo = um?.canUndo ?? false
        let nextRedo = um?.canRedo ?? false
        if canUndo != nextUndo { canUndo = nextUndo }
        if canRedo != nextRedo { canRedo = nextRedo }
    }

    func reset() {
        activeTextView?.undoManager?.removeAllActions()
        refresh()
    }

    @discardableResult
    func undo() -> Bool {
        guard let um = activeTextView?.undoManager, um.canUndo else { return false }
        um.undo()
        refresh()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let um = activeTextView?.undoManager, um.canRedo else { return false }
        um.redo()
        refresh()
        return true
    }

    private func rebindUndoManager(_ undoManager: UndoManager?) {
        guard observedUndoManager !== undoManager else { return }
        for token in observers {
            NotificationCenter.default.removeObserver(token)
        }
        observers.removeAll()
        observedUndoManager = undoManager
        guard let undoManager else { return }
        let names: [Notification.Name] = [
            .NSUndoManagerDidUndoChange,
            .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup,
            .NSUndoManagerCheckpoint
        ]
        for name in names {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: undoManager,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            observers.append(token)
        }
    }
}
