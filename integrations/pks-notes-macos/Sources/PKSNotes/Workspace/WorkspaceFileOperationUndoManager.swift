import Foundation
import LeafspanShared

enum WorkspaceFileUndoOperation: Equatable, Sendable {
    case rename(from: URL, to: URL, workspaceRoot: URL)
    case move(from: URL, to: URL, workspaceRoot: URL)
    case trash(originalURL: URL, trashedURL: URL, isDirectory: Bool, workspaceRoot: URL)

    var workspaceRoot: URL {
        switch self {
        case .rename(_, _, let root), .move(_, _, let root), .trash(_, _, _, let root):
            return root
        }
    }

    var iconName: String {
        switch self {
        case .rename:
            return "pencil"
        case .move:
            return "folder"
        case .trash:
            return "trash"
        }
    }

    func undoMenuTitle(language: AppLanguage) -> String {
        switch self {
        case .rename:
            return language.localized(en: "Undo Rename", zh: "撤销重命名", ja: "名前変更を取り消す")
        case .move:
            return language.localized(en: "Undo Move", zh: "撤销移动", ja: "移動を取り消す")
        case .trash:
            return language.localized(en: "Undo Move to Trash", zh: "撤销移至废纸篓", ja: "ゴミ箱への移動を取り消す")
        }
    }

    func redoMenuTitle(language: AppLanguage) -> String {
        switch self {
        case .rename:
            return language.localized(en: "Redo Rename", zh: "重做重命名", ja: "名前変更をやり直す")
        case .move:
            return language.localized(en: "Redo Move", zh: "重做移动", ja: "移動をやり直す")
        case .trash:
            return language.localized(en: "Redo Move to Trash", zh: "重做移至废纸篓", ja: "ゴミ箱への移動をやり直す")
        }
    }

    func performedToastMessage(language: AppLanguage) -> String {
        switch self {
        case .rename(_, let to, _):
            let name = to.lastPathComponent
            return language.localized(
                en: "Renamed to \"\(name)\"",
                zh: "已重命名为“\(name)”",
                ja: "「\(name)」に名前を変更しました"
            )
        case .move(_, let to, _):
            let name = to.lastPathComponent
            let folder = to.deletingLastPathComponent().lastPathComponent
            return language.localized(
                en: "Moved \"\(name)\" to \"\(folder)\"",
                zh: "已将“\(name)”移至“\(folder)”",
                ja: "「\(name)」を「\(folder)」に移動しました"
            )
        case .trash(let originalURL, _, _, _):
            let name = originalURL.lastPathComponent
            return language.localized(
                en: "Moved \"\(name)\" to Trash",
                zh: "已将“\(name)”移至废纸篓",
                ja: "「\(name)」をゴミ箱に移動しました"
            )
        }
    }

    func undoneToastMessage(language: AppLanguage) -> String {
        switch self {
        case .rename(let from, _, _):
            let name = from.lastPathComponent
            return language.localized(
                en: "Restored name \"\(name)\"",
                zh: "已恢复名称“\(name)”",
                ja: "名前を「\(name)」に戻しました"
            )
        case .move(let from, _, _):
            let name = from.lastPathComponent
            return language.localized(
                en: "Moved \"\(name)\" back",
                zh: "已将“\(name)”移回原位置",
                ja: "「\(name)」を元の場所に戻しました"
            )
        case .trash(let originalURL, _, _, _):
            let name = originalURL.lastPathComponent
            return language.localized(
                en: "Restored \"\(name)\" from Trash",
                zh: "已从废纸篓恢复“\(name)”",
                ja: "ゴミ箱から「\(name)」を復元しました"
            )
        }
    }
}

struct WorkspaceFileUndoToast: Equatable, Identifiable {
    enum ActionKind: Equatable {
        case undo
        case redo
    }

    let id: UUID
    let iconName: String
    let message: String
    let actionLabel: String
    let actionKind: ActionKind
}

/// Manages workspace-level file operation undo/redo history (rename, move, trash)
/// and a non-blocking auto-dismissing toast without interfering with AppKit text Undo.
@MainActor
final class WorkspaceFileOperationUndoManager: ObservableObject {
    static let maxHistoryCount = 25

    @Published private(set) var canUndo: Bool = false
    @Published private(set) var canRedo: Bool = false
    @Published private(set) var isExecuting: Bool = false
    @Published private(set) var toast: WorkspaceFileUndoToast?

    private(set) var undoStack: [WorkspaceFileUndoOperation] = []
    private(set) var redoStack: [WorkspaceFileUndoOperation] = []
    private var dismissTask: Task<Void, Never>?
    var toastDuration: Duration = .seconds(6)

    var latestUndoOperation: WorkspaceFileUndoOperation? { undoStack.last }
    var latestRedoOperation: WorkspaceFileUndoOperation? { redoStack.last }

    func undoMenuTitle(language: AppLanguage) -> String {
        undoStack.last?.undoMenuTitle(language: language)
            ?? language.localized(en: "Undo File Action", zh: "撤销文件操作", ja: "ファイル操作を取り消す")
    }

    func redoMenuTitle(language: AppLanguage) -> String {
        redoStack.last?.redoMenuTitle(language: language)
            ?? language.localized(en: "Redo File Action", zh: "重做文件操作", ja: "ファイル操作をやり直す")
    }

    func record(_ operation: WorkspaceFileUndoOperation, language: AppLanguage = .current) {
        guard !isExecuting else { return }
        undoStack.append(operation)
        if undoStack.count > Self.maxHistoryCount {
            undoStack.removeFirst(undoStack.count - Self.maxHistoryCount)
        }
        redoStack.removeAll()
        syncPublishedFlags()
        showToast(
            iconName: operation.iconName,
            message: operation.performedToastMessage(language: language),
            actionLabel: language.localized(en: "Undo", zh: "撤销", ja: "元に戻す"),
            actionKind: .undo
        )
    }

    func dismissToast() {
        dismissTask?.cancel()
        dismissTask = nil
        toast = nil
    }

    func reset() {
        dismissToast()
        undoStack.removeAll()
        redoStack.removeAll()
        syncPublishedFlags()
    }

    @discardableResult
    func undo(on model: NotesModel, language: AppLanguage = .current) async -> Bool {
        guard !isExecuting, let operation = undoStack.last else { return false }
        guard validateWorkspace(operation.workspaceRoot, model: model, language: language) else {
            return false
        }
        isExecuting = true
        syncPublishedFlags()
        defer {
            isExecuting = false
            syncPublishedFlags()
        }

        let succeeded: Bool
        switch operation {
        case .rename(let from, let to, _):
            succeeded = await model.renameItem(to, to: from.lastPathComponent) != nil
        case .move(let from, let to, _):
            succeeded = await model.moveItem(to, to: from.deletingLastPathComponent()) != nil
        case .trash(let originalURL, let trashedURL, let isDirectory, _):
            succeeded = await restoreTrashedItem(
                trashedURL,
                to: originalURL,
                isDirectory: isDirectory,
                on: model,
                language: language
            )
        }

        guard succeeded else { return false }
        _ = undoStack.popLast()
        redoStack.append(operation)
        syncPublishedFlags()
        showToast(
            iconName: "arrow.uturn.backward.circle",
            message: operation.undoneToastMessage(language: language),
            actionLabel: language.localized(en: "Redo", zh: "重做", ja: "やり直す"),
            actionKind: .redo
        )
        return true
    }

    @discardableResult
    func redo(on model: NotesModel, language: AppLanguage = .current) async -> Bool {
        guard !isExecuting, let operation = redoStack.last else { return false }
        guard validateWorkspace(operation.workspaceRoot, model: model, language: language) else {
            return false
        }
        isExecuting = true
        syncPublishedFlags()
        defer {
            isExecuting = false
            syncPublishedFlags()
        }

        let updatedOperation: WorkspaceFileUndoOperation?
        switch operation {
        case .rename(let from, let to, let root):
            if let result = await model.renameItem(from, to: to.lastPathComponent) {
                updatedOperation = .rename(from: from, to: result.standardizedFileURL, workspaceRoot: root)
            } else {
                updatedOperation = nil
            }
        case .move(let from, let to, let root):
            if let result = await model.moveItem(from, to: to.deletingLastPathComponent()) {
                updatedOperation = .move(from: from, to: result.standardizedFileURL, workspaceRoot: root)
            } else {
                updatedOperation = nil
            }
        case .trash(let originalURL, _, let isDirectory, let root):
            if let newTrashedURL = model.moveToTrash(originalURL) {
                updatedOperation = .trash(
                    originalURL: originalURL,
                    trashedURL: newTrashedURL.standardizedFileURL,
                    isDirectory: isDirectory,
                    workspaceRoot: root
                )
            } else {
                updatedOperation = nil
            }
        }

        guard let restoredEntry = updatedOperation else { return false }
        _ = redoStack.popLast()
        undoStack.append(restoredEntry)
        syncPublishedFlags()
        showToast(
            iconName: restoredEntry.iconName,
            message: restoredEntry.performedToastMessage(language: language),
            actionLabel: language.localized(en: "Undo", zh: "撤销", ja: "元に戻す"),
            actionKind: .undo
        )
        return true
    }

    private func validateWorkspace(
        _ expectedRoot: URL,
        model: NotesModel,
        language: AppLanguage
    ) -> Bool {
        guard let currentRoot = model.root,
              LeafspanWorkspacePathUtilities.isSamePath(currentRoot, expectedRoot) else {
            reset()
            model.message = language.localized(
                en: "The workspace changed before this action could be undone.",
                zh: "工作区已切换，无法撤销此前的文件操作。",
                ja: "ワークスペースが切り替わったため、以前のファイル操作を取り消せません。"
            )
            return false
        }
        return true
    }

    private func syncPublishedFlags() {
        canUndo = !undoStack.isEmpty && !isExecuting
        canRedo = !redoStack.isEmpty && !isExecuting
    }

    private func showToast(
        iconName: String,
        message: String,
        actionLabel: String,
        actionKind: WorkspaceFileUndoToast.ActionKind
    ) {
        dismissTask?.cancel()
        let toastID = UUID()
        toast = WorkspaceFileUndoToast(
            id: toastID,
            iconName: iconName,
            message: message,
            actionLabel: actionLabel,
            actionKind: actionKind
        )
        let delay = toastDuration
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.toast?.id == toastID else { return }
            self.toast = nil
            self.dismissTask = nil
        }
    }

    private func restoreTrashedItem(
        _ trashedURL: URL,
        to originalURL: URL,
        isDirectory: Bool,
        on model: NotesModel,
        language: AppLanguage
    ) async -> Bool {
        guard model.fileOperationInProgress == nil else {
            model.message = AppLanguage.current.text("Another file operation is still in progress.")
            return false
        }
        guard let workspaceRoot = model.root,
              WorkspaceFiles.contains(originalURL, in: workspaceRoot) else {
            model.message = language.localized(
                en: "The original folder is outside the current workspace.",
                zh: "原路径不在当前工作区内。",
                ja: "元の場所は現在のワークスペース外にあります。"
            )
            return false
        }

        let source = trashedURL.standardizedFileURL
        let destination = originalURL.standardizedFileURL
        let parentFolder = destination.deletingLastPathComponent()

        model.fileOperationInProgress = destination
        defer {
            if model.fileOperationInProgress?.standardizedFileURL == destination {
                model.fileOperationInProgress = nil
            }
        }

        

        let outcome: RestoreOutcome = await Task.detached(priority: .userInitiated) {
            Self.performTrashRestore(source: source, destination: destination, parentFolder: parentFolder, workspaceRoot: workspaceRoot)
        }.value

        guard let currentRoot = model.root,
              LeafspanWorkspacePathUtilities.isSamePath(currentRoot, workspaceRoot) else {
            return false
        }

        switch outcome {
        case .restored:
            LeafspanWorkspaceSearchCache.shared.invalidate(path: destination.path)
            model.scheduleFilesystemMutationRefresh(
                parentFolders: [parentFolder],
                globalIndexHandled: false
            )
            model.message = nil
            return true
        case .missingInTrash:
            model.message = language.localized(
                en: "This item is no longer in the Trash.",
                zh: "该项目已不在废纸篓中，无法恢复。",
                ja: "この項目はゴミ箱に残っていないため復元できません。"
            )
            return false
        case .destinationExists:
            model.message = language.localized(
                en: "A file or folder already exists at the original location.",
                zh: "原位置已存在同名文件或文件夹，无法覆盖恢复。",
                ja: "元の場所に同名のファイルまたはフォルダがすでに存在します。"
            )
            return false
        case .failed(let description):
            let prefix = language.localized(
                en: "Could not restore from Trash",
                zh: "无法从废纸篓恢复",
                ja: "ゴミ箱から復元できませんでした"
            )
            model.message = "\(prefix): \(description)"
            return false
        }
    }

    private enum RestoreOutcome: Sendable {
        case restored
        case missingInTrash
        case destinationExists
        case failed(String)
    }

    private nonisolated static func performTrashRestore(
        source: URL,
        destination: URL,
        parentFolder: URL,
        workspaceRoot: URL
    ) -> RestoreOutcome {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return .missingInTrash }
        if LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: destination, replacing: source) {
            return .destinationExists
        }
        let sharedTrashDir = LeafspanDocumentTrashManager.trashDirectoryURL(for: workspaceRoot).resolvingSymlinksInPath()
        let sourceEntryDir = source.deletingLastPathComponent().resolvingSymlinksInPath()
        if sourceEntryDir.deletingLastPathComponent().path == sharedTrashDir.path {
            do {
                _ = try LeafspanDocumentTrashManager.restore(sourceEntryDir.lastPathComponent, workspaceRoot: workspaceRoot, fileManager: fm)
                return .restored
            } catch LeafspanDocumentTrashError.missingTrashedItem, LeafspanDocumentTrashError.invalidTrashRecord {
                return .missingInTrash
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        do {
            if !fm.fileExists(atPath: parentFolder.path) {
                try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(at: parentFolder, withIntermediateDirectories: true)
            }
            try fm.moveItem(at: source, to: destination)
            return .restored
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
