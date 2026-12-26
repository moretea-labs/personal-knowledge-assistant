import Foundation
import LeafspanShared

enum WorkspaceShortNoteError: LocalizedError, Equatable, Sendable {
    case operationInProgress
    case saveRequired
    case saveFailed(String)
    case cannotManage

    var errorDescription: String? {
        let isChinese = AppLanguage.current.resolved == .simplifiedChinese
        switch self {
        case .operationInProgress:
            return AppLanguage.current.text("Another file operation is still in progress.")
        case .saveRequired:
            return isChinese
                ? "请先保存或处理当前笔记的未保存更改，再执行此操作。"
                : "Save or resolve changes to the current note before continuing."
        case .saveFailed(let reason):
            return reason
        case .cannotManage:
            return isChinese
                ? "仅支持对当前工作区内的短笔记执行此操作。"
                : "This action is only available for short notes inside the active workspace."
        }
    }
}

/// Serializes sidebar Short Notes mutations (pin, promote, merge-read, trash)
/// with active primary `NotesModel` and secondary `DocumentSession` editing
/// state so unsaved edits are flushed and removed/updated notes never stay
/// stale or get resurrected by pending autosave.
@MainActor
final class WorkspaceShortNoteCoordinator {
    static let shared = WorkspaceShortNoteCoordinator()

    func prepareForRead(
        urls: [URL],
        model: NotesModel,
        secondarySession: DocumentSession? = nil
    ) async throws {
        let targets = Set(urls.map(\.standardizedFileURL))
        if let selected = model.selected?.standardizedFileURL,
           targets.contains(selected),
           model.isDirty {
            guard await model.saveAsync(), !model.isDirty else {
                throw WorkspaceShortNoteError.saveRequired
            }
        }
        try await Self.flushSecondarySessionIfNeeded(secondarySession, matching: targets)
    }

    func togglePin(
        at url: URL,
        model: NotesModel,
        secondarySession: DocumentSession? = nil
    ) async throws -> Bool {
        let target = url.standardizedFileURL
        guard let root = model.root, WorkspaceFiles.contains(target, in: root) else {
            throw WorkspaceShortNoteError.cannotManage
        }
        guard model.fileOperationInProgress == nil else {
            throw WorkspaceShortNoteError.operationInProgress
        }

        if model.selected?.standardizedFileURL == target && model.isDirty {
            guard await model.saveAsync(), !model.isDirty else {
                throw WorkspaceShortNoteError.saveRequired
            }
        }
        try await Self.flushSecondarySessionIfNeeded(secondarySession, matching: [target])

        model.setShortNoteOperationInProgress(target)
        defer {
            if model.fileOperationInProgress?.standardizedFileURL == target {
                model.setShortNoteOperationInProgress(nil)
            }
        }

        let pinned = try await Task.detached(priority: .userInitiated) {
            try LeafspanShortNoteStore.togglePin(at: target)
        }.value

        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.path)
        model.reloadUnmodifiedNoteIfOpen(at: target)
        await Self.reloadSecondarySessionIfMounted(secondarySession, at: target)
        return pinned
    }

    func promoteToLongNote(
        at url: URL,
        model: NotesModel,
        secondarySession: DocumentSession? = nil
    ) async throws -> URL {
        let target = url.standardizedFileURL
        guard let root = model.root, model.canManage(target) else {
            throw WorkspaceShortNoteError.cannotManage
        }
        guard model.fileOperationInProgress == nil else {
            throw WorkspaceShortNoteError.operationInProgress
        }

        if model.selected?.standardizedFileURL == target && model.isDirty {
            guard await model.saveAsync(), !model.isDirty else {
                throw WorkspaceShortNoteError.saveRequired
            }
        }
        try await Self.flushSecondarySessionIfNeeded(secondarySession, matching: [target])

        model.setShortNoteOperationInProgress(target)
        defer {
            if model.fileOperationInProgress?.standardizedFileURL == target {
                model.setShortNoteOperationInProgress(nil)
            }
        }

        let wasActive = model.selected?.standardizedFileURL == target
            || model.requestedNote?.standardizedFileURL == target
        let promoted = try await Task.detached(priority: .userInitiated) {
            try LeafspanShortNoteStore.promoteToLongNote(at: target, workspaceRoot: root)
        }.value.standardizedFileURL

        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.path)
        LeafspanWorkspaceSearchCache.shared.invalidate(path: promoted.path)
        model.applyShortNotePromotion(from: target, to: promoted, wasActive: wasActive)
        await Self.reloadSecondarySessionIfMounted(secondarySession, at: promoted)
        return promoted
    }

    func deleteShortNote(
        at url: URL,
        model: NotesModel,
        secondarySession: DocumentSession? = nil
    ) async -> Bool {
        let target = url.standardizedFileURL
        do {
            try await Self.flushSecondarySessionIfNeeded(secondarySession, matching: [target])
        } catch {
            model.message = error.localizedDescription
            return false
        }
        return model.moveToTrash(target) != nil
    }

    private static func flushSecondarySessionIfNeeded(
        _ session: DocumentSession?,
        matching targets: Set<URL>
    ) async throws {
        guard let session,
              let sessionURL = session.fileURL?.standardizedFileURL,
              targets.contains(sessionURL),
              session.isDirty else {
            return
        }
        switch await DocumentSessionPersistence.flush(session) {
        case .saved, .unavailable:
            return
        case .failed(let message):
            throw WorkspaceShortNoteError.saveFailed(message)
        }
    }

    private static func reloadSecondarySessionIfMounted(
        _ session: DocumentSession?,
        at url: URL
    ) async {
        let target = url.standardizedFileURL
        guard let session,
              session.fileURL?.standardizedFileURL == target,
              !session.isDirty else {
            return
        }
        if case .success(let reloaded) = await DocumentSessionPersistence.openSession(
            at: target,
            readingMode: session.readingMode
        ),
           session.fileURL?.standardizedFileURL == target,
           !session.isDirty {
            session.reset(
                to: target,
                content: reloaded.draft,
                textEncoding: reloaded.textEncoding,
                lineEnding: reloaded.lineEnding
            )
        }
    }
}

/// Pure reload policy keeping `SidebarShortNotesView` synchronized with Voice Flash Capture,
/// `NotesModel.refresh()`, in-editor `.leafspanMacMarkdownDidSave` events, and external sync.
enum SidebarShortNotesSyncPolicy: Sendable {
    static func reloadTaskKey(
        root: URL?,
        workspaceRevision: UInt64,
        reloadNonce: Int
    ) -> String {
        "\(root?.standardizedFileURL.path ?? ""):\(workspaceRevision):\(reloadNonce)"
    }

    static func shouldReloadForSavedMarkdown(
        url: URL,
        workspaceRoot: URL,
        knownShortNoteURLs: Set<URL>
    ) -> Bool {
        guard WorkspaceFiles.contains(url, in: workspaceRoot) else { return false }
        let target = url.standardizedFileURL
        if knownShortNoteURLs.contains(target) {
            return true
        }
        guard target.pathExtension.lowercased() == "md" else { return false }
        let relPath = relativePath(for: target, workspaceRoot: workspaceRoot)
        if LeafspanShortNoteParser.isInShortNotesFolder(relativePath: relPath) {
            return true
        }
        guard let handle = try? FileHandle(forReadingFrom: target) else { return false }
        defer { try? handle.close() }
        guard let prefixData = try? handle.read(upToCount: 4096),
              !prefixData.isEmpty,
              case .success(let decoded) = LeafspanTextEncodingPolicy.decodePrefix(prefixData) else {
            return false
        }
        return LeafspanShortNoteParser.isShortNote(markdown: decoded.textNormalizedLF, relativePath: relPath)
    }

    private static func relativePath(for url: URL, workspaceRoot: URL) -> String {
        let stdPath = url.standardizedFileURL.path
        let stdRoot = workspaceRoot.standardizedFileURL.path
        let stdPrefix = stdRoot == "/" ? "/" : (stdRoot.hasSuffix("/") ? stdRoot : stdRoot + "/")
        if stdPath.hasPrefix(stdPrefix) {
            return String(stdPath.dropFirst(stdPrefix.count))
        }
        let canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalRoot = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let canonicalPrefix = canonicalRoot == "/" ? "/" : (canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/")
        if canonicalPath.hasPrefix(canonicalPrefix) {
            return String(canonicalPath.dropFirst(canonicalPrefix.count))
        }
        return url.lastPathComponent
    }
}
