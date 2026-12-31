import Darwin
import Foundation
import LeafspanShared

/// Coordinates workspace rename, move, and copy workflows (validation, dirty-state
/// checks, link repair, and surface/index synchronization) outside `NotesModel`.
@MainActor
enum WorkspaceItemTransferCoordinator {
    struct Host {
        let root: () -> URL?
        let canManage: (URL) -> Bool
        let selected: () -> URL?
        let previewPDF: () -> URL?
        let setPreviewPDF: (URL?) -> Void
        let previewImage: () -> URL?
        let setPreviewImage: (URL?) -> Void
        let previewLeafnote: () -> URL?
        let setPreviewLeafnote: (URL?) -> Void
        let requestedNote: () -> URL?
        let draftRevision: () -> UInt64
        let isDirty: () -> Bool
        let draft: () -> String
        let baseline: () -> String
        let applyRelocatedRelatedEdit: (WorkspaceLinkRelocation.RelatedEdit) -> Void
        let fileOperationInProgress: () -> URL?
        let setFileOperationInProgress: (URL?) -> Void
        let secondarySessions: () -> [DocumentSession]
        let confirmLeavingNote: (NotesModel.UnsavedNoteDecision?) -> Bool
        let saveAsync: () async -> Bool
        let invalidateGlobalFileIndex: () -> Void
        let ensureGlobalFileIndex: () async -> Bool
        let globalFileIndexSnapshot: () -> WorkspaceFileIndexSnapshot?
        let applyPathMutation: (WorkspacePathMutation) -> Bool
        let patchGlobalFileIndex: ((WorkspaceFileIndexSnapshot) -> WorkspaceFileIndexSnapshot) -> Bool
        let refresh: (Bool) -> Void
        let scheduleFilesystemMutationRefresh: ([URL], Bool) -> Void
        let loadNote: (URL) -> Void
        let setMessage: (String?) -> Void
    }

    private typealias RelocationSurfaceSnapshot = DualPaneRelocationCoordinator.SurfaceSnapshot
    private typealias PreparedRelocationLinks = DualPaneRelocationCoordinator.PreparedLinks

    private struct ValidatedFolderTransfer {
        let target: URL
        let folder: URL
        let destination: URL
        let root: URL
        let targetIsDirectory: Bool
    }

    static func isInside(_ url: URL?, item: URL) -> Bool {
        guard let url else { return false }
        let lhs = url.standardizedFileURL.path
        let rhs = item.standardizedFileURL.path
        return lhs == rhs || lhs.hasPrefix(rhs + "/")
    }

    static func renameItem(
        _ item: URL,
        to enteredName: String,
        navigationDecision: NotesModel.UnsavedNoteDecision?,
        host: Host
    ) async -> URL? {
        let target = item.standardizedFileURL
        guard host.canManage(target) else {
            host.setMessage(AppLanguage.current.text("Only existing files inside the notes folder can be renamed."))
            return nil
        }
        let stem = enteredName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stem.isEmpty, stem != ".", stem != "..", !stem.hasPrefix("."),
              !stem.contains("/"), !stem.contains("\\"), !stem.contains(":"),
              !stem.contains("\0") else {
            host.setMessage(AppLanguage.current.text("Enter a filename without slashes or special path characters."))
            return nil
        }
        let isOpaquePackage = WorkspaceFiles.isOpaqueDocumentPackage(target)
        let isFolder = !isOpaquePackage && ((try? target.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        let suffix = isFolder || target.pathExtension.isEmpty ? "" : "." + target.pathExtension
        let bareName = !suffix.isEmpty && stem.lowercased().hasSuffix(suffix.lowercased())
            ? String(stem.dropLast(suffix.count)) : stem
        guard !bareName.isEmpty else {
            host.setMessage(AppLanguage.current.text("Enter a valid filename."))
            return nil
        }
        let destination = target.deletingLastPathComponent()
            .appendingPathComponent(bareName + suffix).standardizedFileURL
        guard let root = host.root(), WorkspaceFiles.contains(destination, in: root) else {
            host.setMessage(AppLanguage.current.text("The new name is outside the notes folder."))
            return nil
        }
        if destination == target { return target }
        guard !LeafspanCoordinatedFileIO.hasConflictingItemOrPlaceholder(at: destination, replacing: target) else {
            host.setMessage(AppLanguage.current.text("A file or folder with this name already exists."))
            return nil
        }
        return await relocateItem(
            from: target,
            to: destination,
            isDirectory: isFolder,
            root: root,
            parentFolders: [target.deletingLastPathComponent()],
            failureKey: "Could not rename file",
            navigationDecision: navigationDecision,
            host: host
        )
    }

    static func moveItem(
        _ item: URL,
        to directory: URL,
        navigationDecision: NotesModel.UnsavedNoteDecision?,
        host: Host
    ) async -> URL? {
        guard let request = validateFolderTransfer(
            item: item,
            to: directory,
            allowSameDestination: true,
            selfContainmentMessageKey: "A folder cannot be moved inside itself.",
            host: host
        ) else { return nil }
        if request.destination == request.target { return request.target }
        return await relocateItem(
            from: request.target,
            to: request.destination,
            isDirectory: request.targetIsDirectory,
            root: request.root,
            parentFolders: [request.target.deletingLastPathComponent(), request.folder],
            failureKey: "Could not move item",
            navigationDecision: navigationDecision,
            host: host
        )
    }

    static func copyItem(_ item: URL, to directory: URL, host: Host) async -> URL? {
        guard let request = validateFolderTransfer(
            item: item,
            to: directory,
            allowSameDestination: false,
            selfContainmentMessageKey: "A folder cannot be copied inside itself.",
            host: host
        ) else { return nil }

        let target = request.target
        let folder = request.folder
        let destination = request.destination
        let targetIsDirectory = request.targetIsDirectory
        let root = request.root

        let selectedInsideCopy = isInside(host.selected(), item: target)
        if selectedInsideCopy && host.isDirty() {
            guard await host.saveAsync(), !host.isDirty() else { return nil }
        }
        let copySessions = host.secondarySessions()
        let secondaryCopyState = await DualPaneRelocationCoordinator.flushDirtySessionsInsideTarget(
            target: target,
            sessions: copySessions
        )
        if let errorMessage = secondaryCopyState.errorMessage {
            host.setMessage(errorMessage)
            return nil
        }
        guard host.fileOperationInProgress() == nil else {
            host.setMessage(AppLanguage.current.text("Another file operation is still in progress."))
            return nil
        }
        host.setFileOperationInProgress(target)
        defer {
            if host.fileOperationInProgress()?.standardizedFileURL == target {
                host.setFileOperationInProgress(nil)
            }
        }

        guard await hydrateCopySourceIfNeeded(target, isDirectory: targetIsDirectory, root: root, host: host) else {
            return nil
        }

        let selectedBeforeCopy = host.selected()
        let draftRevisionBeforeCopy = host.draftRevision()
        let isMarkdown = ["md", "markdown"].contains(target.pathExtension.lowercased())
        guard let repair = await prepareCopyLinkRepair(
            from: target,
            to: destination,
            isDirectory: targetIsDirectory,
            isMarkdown: isMarkdown,
            root: root,
            host: host
        ) else { return nil }

        guard host.selected() == selectedBeforeCopy,
              (!selectedInsideCopy || host.draftRevision() == draftRevisionBeforeCopy),
              DualPaneRelocationCoordinator.verifySessionsUnchangedForCopy(
                  target: target,
                  sessions: host.secondarySessions(),
                  recordedRevisions: secondaryCopyState.revisionsBySessionID
              ),
              repair.direct.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true,
              repair.folder.map(WorkspaceLinkRelocation.relatedSourcesAreCurrent) ?? true else {
            host.setMessage(AppLanguage.current.text("The file changed while preparing the file operation. Try again."))
            return nil
        }

        let copyError = await Task.detached(priority: .userInitiated) { () -> Error? in
            do {
                try LeafspanSafeFileCopier.copyItemSafely(
                    from: target,
                    to: destination,
                    workspaceRoot: root
                )
                return nil
            } catch {
                return error
            }
        }.value
        if let copyError {
            host.setMessage("\(AppLanguage.current.text("Could not copy item")): \(WorkspaceSafeCopyHelper.copyFailureReason(for: copyError))")
            return nil
        }

        await finalizeCopyOutcome(
            from: target,
            to: destination,
            folder: folder,
            directRepair: repair.direct,
            folderRepair: repair.folder,
            host: host
        )
        return destination
    }

    private static func validateFolderTransfer(
        item: URL,
        to directory: URL,
        allowSameDestination: Bool,
        selfContainmentMessageKey: String,
        host: Host
    ) -> ValidatedFolderTransfer? {
        let target = item.standardizedFileURL
        let folder = directory.standardizedFileURL
        guard host.canManage(target), let root = host.root(),
              (folder == root.standardizedFileURL || WorkspaceFiles.contains(folder, in: root)) else {
            host.setMessage(AppLanguage.current.text("Choose a destination inside the notes folder."))
            return nil
        }
        var info = Darwin.stat()
        guard folder.path.withCString({ Darwin.lstat($0, &info) }) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            host.setMessage(AppLanguage.current.text("Choose an existing destination folder."))
            return nil
        }
        var targetInfo = Darwin.stat()
        guard target.path.withCString({ Darwin.lstat($0, &targetInfo) }) == 0 else {
            host.setMessage(AppLanguage.current.text("The original item is no longer available."))
            return nil
        }
        let targetIsDirectory = (targetInfo.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR)
        if targetIsDirectory && (folder == target || folder.path.hasPrefix(target.path + "/")) {
            host.setMessage(AppLanguage.current.text(selfContainmentMessageKey))
            return nil
        }
        let destination = folder.appendingPathComponent(target.lastPathComponent).standardizedFileURL
        if destination == target {
            if allowSameDestination {
                return ValidatedFolderTransfer(
                    target: target,
                    folder: folder,
                    destination: destination,
                    root: root,
                    targetIsDirectory: targetIsDirectory
                )
            }
            host.setMessage(AppLanguage.current.text("The destination already contains an item with this name."))
            return nil
        }
        guard !LeafspanCoordinatedFileIO.hasExistingItemOrPlaceholder(at: destination) else {
            host.setMessage(AppLanguage.current.text("The destination already contains an item with this name."))
            return nil
        }
        return ValidatedFolderTransfer(
            target: target,
            folder: folder,
            destination: destination,
            root: root,
            targetIsDirectory: targetIsDirectory
        )
    }

    private static func relocateItem(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        root: URL,
        parentFolders: [URL],
        failureKey: String,
        navigationDecision: NotesModel.UnsavedNoteDecision?,
        host: Host
    ) async -> URL? {
        let snapshot = captureRelocationSurfaceSnapshot(for: target, host: host)
        if snapshot.affected && !host.confirmLeavingNote(navigationDecision) { return nil }
        if !snapshot.affected && host.isDirty() {
            guard await host.saveAsync(), !host.isDirty() else { return nil }
        }
        guard let secondaryPrep = await DualPaneRelocationCoordinator.prepareDirtySessionsForRelocation(
            target: target,
            root: root,
            sessions: host.secondarySessions(),
            decision: navigationDecision
        ) else { return nil }
        if let errorMessage = secondaryPrep.errorMessage {
            host.setMessage(errorMessage)
            return nil
        }
        guard host.fileOperationInProgress() == nil else {
            host.setMessage(AppLanguage.current.text("Another file operation is still in progress."))
            return nil
        }
        host.setFileOperationInProgress(target)
        defer {
            if host.fileOperationInProgress()?.standardizedFileURL == target {
                host.setFileOperationInProgress(nil)
            }
        }
        guard let plans = await prepareRelocationLinks(
            from: target,
            to: destination,
            isDirectory: isDirectory,
            root: root,
            host: host
        ) else { return nil }

        let selectedRelatedEdit = snapshot.selected.flatMap { selected in
            plans.related.edits.first {
                $0.source.standardizedFileURL == selected.standardizedFileURL
            }
        }
        guard verifyRelocationStateUnchanged(
            target: target,
            snapshot: snapshot,
            plans: plans,
            selectedRelatedEdit: selectedRelatedEdit,
            secondarySnapshot: secondaryPrep.snapshot,
            navigationDecision: navigationDecision,
            host: host
        ) else { return nil }

        do {
            try LeafspanCoordinatedFileIO.coordinatedMove(from: target, to: destination)
            await finalizeRelocation(
                from: target,
                to: destination,
                isDirectory: isDirectory,
                parentFolders: parentFolders,
                snapshot: snapshot,
                plans: plans,
                selectedRelatedEdit: selectedRelatedEdit,
                host: host
            )
            return destination
        } catch {
            host.setMessage("\(AppLanguage.current.text(failureKey)): \(error.localizedDescription)")
            return nil
        }
    }

    private static func captureRelocationSurfaceSnapshot(
        for target: URL,
        host: Host
    ) -> RelocationSurfaceSnapshot {
        let selected = host.selected()
        let pdf = host.previewPDF()
        let image = host.previewImage()
        let leafnote = host.previewLeafnote()
        let requested = host.requestedNote()
        let affected = isInside(selected, item: target)
            || isInside(pdf, item: target)
            || isInside(image, item: target)
            || isInside(leafnote, item: target)
            || isInside(requested, item: target)
        return RelocationSurfaceSnapshot(
            selected: selected, pdf: pdf, image: image,
            leafnote: leafnote, requested: requested,
            draftRevision: host.draftRevision(), affected: affected
        )
    }

    private static func prepareRelocationLinks(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        root: URL,
        host: Host
    ) async -> PreparedRelocationLinks? {
        host.invalidateGlobalFileIndex()
        guard await host.ensureGlobalFileIndex(), host.root() == root else {
            host.setMessage(AppLanguage.current.text("The file changed while preparing the path change. Try again."))
            return nil
        }
        guard let fileIndex = host.globalFileIndexSnapshot() else {
            host.setMessage(AppLanguage.current.text("The file index is not ready. Try again."))
            return nil
        }
        switch await DualPaneRelocationCoordinator.prepareRelocationLinks(
            from: target,
            to: destination,
            isDirectory: isDirectory,
            root: root,
            fileIndex: fileIndex
        ) {
        case .success(let prepared):
            return prepared
        case .failure(let error):
            host.setMessage("\(AppLanguage.current.text("Could not prepare path change")): \(error.localizedDescription)")
            return nil
        }
    }

    private static func verifyRelocationStateUnchanged(
        target: URL,
        snapshot: RelocationSurfaceSnapshot,
        plans: PreparedRelocationLinks,
        selectedRelatedEdit: WorkspaceLinkRelocation.RelatedEdit?,
        secondarySnapshot: DualPaneRelocationCoordinator.SecondarySnapshot,
        navigationDecision: NotesModel.UnsavedNoteDecision?,
        host: Host
    ) -> Bool {
        let surfacesUnchanged = host.selected() == snapshot.selected
            && host.previewPDF() == snapshot.pdf
            && host.previewImage() == snapshot.image
            && host.previewLeafnote() == snapshot.leafnote
            && host.requestedNote() == snapshot.requested
        let draftRevision = host.draftRevision()
        let isDirty = host.isDirty()
        let draftUnchanged = (!snapshot.affected || draftRevision == snapshot.draftRevision)
            && (selectedRelatedEdit == nil || (!isDirty && draftRevision == snapshot.draftRevision))
        let sourcesCurrent = (plans.own.map({ WorkspaceLinkRelocation.sourceIsCurrent($0, at: target) }) ?? true)
            && WorkspaceLinkRelocation.relatedSourcesAreCurrent(plans.related)
        guard surfacesUnchanged, draftUnchanged, sourcesCurrent else {
            host.setMessage(
                selectedRelatedEdit != nil && isDirty
                    ? AppLanguage.current.text("Save or resolve the current note before changing this path because one of its links must be updated.")
                    : AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            )
            return false
        }
        if let secondaryError = DualPaneRelocationCoordinator.verifySessionsUnchanged(
            target: target,
            relatedEdits: plans.related.edits,
            sessions: host.secondarySessions(),
            snapshot: secondarySnapshot,
            decision: navigationDecision
        ) {
            host.setMessage(secondaryError)
            return false
        }
        return true
    }

    private static func finalizeRelocation(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        parentFolders: [URL],
        snapshot: RelocationSurfaceSnapshot,
        plans: PreparedRelocationLinks,
        selectedRelatedEdit: WorkspaceLinkRelocation.RelatedEdit?,
        host: Host
    ) async {
        let applyResult = await DualPaneRelocationCoordinator.applyRelocationLinksAndHistory(
            from: target,
            to: destination,
            isDirectory: isDirectory,
            workspaceRoot: host.root(),
            plans: plans
        )

        let repaired = applyResult.ownRepaired
        let relatedRepaired = applyResult.relatedOutcome.succeeded
        if relatedRepaired, !snapshot.affected, let edit = selectedRelatedEdit,
           host.selected()?.standardizedFileURL == edit.source.standardizedFileURL,
           host.draft() == edit.original, host.baseline() == edit.original {
            host.applyRelocatedRelatedEdit(edit)
        }
        DualPaneRelocationCoordinator.syncSessionsAfterRelocation(
            from: target,
            to: destination,
            sessions: host.secondarySessions(),
            ownPrepared: plans.own,
            ownRepaired: repaired,
            relatedPlan: plans.related,
            relatedRepaired: relatedRepaired
        )
        rebaseRelocatedSurfaces(snapshot: snapshot, from: target, to: destination, host: host)
        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.standardizedFileURL.path)
        LeafspanWorkspaceSearchCache.shared.invalidate(path: destination.standardizedFileURL.path)
        let indexPatched = host.applyPathMutation(.init(oldURL: target, newURL: destination))
        if isDirectory {
            host.refresh(indexPatched)
        } else {
            host.scheduleFilesystemMutationRefresh(parentFolders, indexPatched)
        }
        host.setMessage(
            DualPaneRelocationCoordinator.relocationStatusMessage(
                ownRepaired: repaired,
                relatedRepaired: relatedRepaired,
                plans: plans,
                relatedOutcome: applyResult.relatedOutcome,
                historyRelocationFailed: applyResult.historyFailed
            )
        )
    }

    private static func rebaseRelocatedSurfaces(
        snapshot: RelocationSurfaceSnapshot,
        from target: URL,
        to destination: URL,
        host: Host
    ) {
        func rebased(_ url: URL?) -> URL? {
            guard let url, isInside(url, item: target) else { return nil }
            let lhs = url.standardizedFileURL.path
            let rhs = target.standardizedFileURL.path
            if lhs == rhs { return destination }
            return destination.appendingPathComponent(String(lhs.dropFirst(rhs.count + 1)))
        }

        if let newSelected = rebased(snapshot.selected) ?? rebased(snapshot.requested) {
            host.loadNote(newSelected)
        } else if let newPDF = rebased(snapshot.pdf) {
            host.setPreviewPDF(newPDF)
        } else if let newImage = rebased(snapshot.image) {
            host.setPreviewImage(newImage)
        } else if let newLeafnote = rebased(snapshot.leafnote) {
            host.setPreviewLeafnote(newLeafnote)
        }
    }

    private static func hydrateCopySourceIfNeeded(
        _ target: URL,
        isDirectory: Bool,
        root: URL,
        host: Host
    ) async -> Bool {
        guard !Task.isCancelled else { return false }
        do {
            try await WorkspaceSafeCopyHelper.hydrateAndValidateSource(target, isDirectory: isDirectory)
            try Task.checkCancellation()
        } catch is CancellationError {
            return false
        } catch {
            let failure = AppLanguage.current.text("Could not copy item")
            host.setMessage("\(failure): \(WorkspaceSafeCopyHelper.copyFailureReason(for: error))")
            return false
        }

        guard LeafspanWorkspacePathUtilities.isSamePath(host.root(), root),
              WorkspaceFiles.contains(target, in: root) else {
            host.setMessage(AppLanguage.current.text("The original item is no longer available."))
            return false
        }
        var hydratedTargetInfo = Darwin.stat()
        let expectedMode = isDirectory ? mode_t(S_IFDIR) : mode_t(S_IFREG)
        guard target.path.withCString({ Darwin.lstat($0, &hydratedTargetInfo) }) == 0,
              (hydratedTargetInfo.st_mode & mode_t(S_IFMT)) == expectedMode else {
            host.setMessage(AppLanguage.current.text("The original item is no longer available."))
            return false
        }
        return true
    }

    private static func prepareCopyLinkRepair(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        isMarkdown: Bool,
        root: URL,
        host: Host
    ) async -> (direct: WorkspaceLinkRelocation.Prepared?, folder: WorkspaceLinkRelocation.RelatedPlan?)? {
        guard isDirectory || isMarkdown else { return (nil, nil) }
        host.invalidateGlobalFileIndex()
        guard await host.ensureGlobalFileIndex(), host.root() == root else {
            host.setMessage(AppLanguage.current.text("The file changed while preparing the file operation. Try again."))
            return nil
        }
        guard let fileIndex = host.globalFileIndexSnapshot() else {
            host.setMessage(AppLanguage.current.text("The file index is not ready. Try again."))
            return nil
        }
        if isDirectory {
            do {
                let folderRepair = try await WorkspaceLinkRelocation.prepareCopiedSources(
                    from: target,
                    to: destination,
                    root: root,
                    fileIndex: fileIndex
                )
                return (nil, folderRepair)
            } catch {
                host.setMessage("\(AppLanguage.current.text("Could not prepare file operation")): \(error.localizedDescription)")
                return nil
            }
        }
        do {
            let directRepair = try await WorkspaceLinkRelocation.prepare(
                from: target,
                to: destination,
                root: root,
                fileIndex: fileIndex
            )
            return (directRepair, nil)
        } catch {
            host.setMessage("\(AppLanguage.current.text("Could not prepare file operation")): \(error.localizedDescription)")
            return nil
        }
    }

    private static func finalizeCopyOutcome(
        from target: URL,
        to destination: URL,
        folder: URL,
        directRepair: WorkspaceLinkRelocation.Prepared?,
        folderRepair: WorkspaceLinkRelocation.RelatedPlan?,
        host: Host
    ) async {
        let applyResult = await DualPaneRelocationCoordinator.applyCopyLinks(
            to: destination,
            directRepair: directRepair,
            folderRepair: folderRepair
        )
        let indexPatched = host.patchGlobalFileIndex {
            $0.copyingSubtree(from: target, to: destination)
        }
        host.scheduleFilesystemMutationRefresh([folder], indexPatched)
        host.setMessage(
            DualPaneRelocationCoordinator.copyStatusMessage(
                directRepair: directRepair,
                folderRepair: folderRepair,
                applyResult: applyResult
            )
        )
    }
}
