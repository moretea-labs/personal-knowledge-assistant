import Foundation
import LeafspanShared

/// Weakly tracks active secondary `DocumentSession` instances across open
/// windows so workspace rename, move, and copy operations stay coherent with
/// split-pane editing state without retaining closed windows.
@MainActor
final class SecondarySessionRegistry {
    private final class WeakBox {
        weak var session: DocumentSession?
        init(_ session: DocumentSession) {
            self.session = session
        }
    }

    private var boxes: [ObjectIdentifier: WeakBox] = [:]

    func register(_ session: DocumentSession?, for ownerKey: ObjectIdentifier) {
        if let session {
            boxes[ownerKey] = WeakBox(session)
        } else {
            boxes.removeValue(forKey: ownerKey)
        }
    }

    func activeSessions() -> [DocumentSession] {
        var staleKeys: [ObjectIdentifier] = []
        var result: [DocumentSession] = []
        var seenIDs = Set<UUID>()
        for (key, box) in boxes {
            if let session = box.session {
                if seenIDs.insert(session.id).inserted {
                    result.append(session)
                }
            } else {
                staleKeys.append(key)
            }
        }
        for key in staleKeys {
            boxes.removeValue(forKey: key)
        }
        return result
    }
}

/// Coordinates dirty secondary `DocumentSession` flushing, mid-flight race
/// guards, and post-relocation content/path synchronization during macOS
/// workspace rename, move, and copy operations.
@MainActor
enum DualPaneRelocationCoordinator {
    struct SurfaceSnapshot {
        let selected, pdf, image, leafnote, requested: URL?
        let draftRevision: UInt64
        let affected: Bool
    }

    struct PreparedLinks {
        let own: WorkspaceLinkRelocation.Prepared?
        let related: WorkspaceLinkRelocation.RelatedPlan
    }

    struct SecondarySnapshot {
        let revisionsBySessionID: [UUID: UInt64]
    }

    static func formatFileList(_ names: [String], maxShown: Int = 3) -> String {
        guard !names.isEmpty else { return "" }
        var unique: [String] = []
        var seen = Set<String>()
        for name in names where !name.isEmpty {
            if seen.insert(name).inserted {
                unique.append(name)
            }
        }
        guard !unique.isEmpty else { return "" }
        if unique.count <= maxShown {
            return unique.joined(separator: ", ")
        }
        let head = unique.prefix(maxShown).joined(separator: ", ")
        return "\(head) (+\(unique.count - maxShown))"
    }

    static func relocationStatusMessage(
        ownRepaired: Bool?,
        relatedRepaired: Bool,
        plans: PreparedLinks,
        relatedOutcome: WorkspaceLinkRelocation.ApplyOutcome? = nil,
        historyRelocationFailed: Bool = false
    ) -> String? {
        let skippedLinkSources = plans.related.skippedCloudFiles + plans.related.skippedUnavailableFiles
        var warnings: [String] = []

        if let outcome = relatedOutcome, !outcome.rollbackFailedFileNames.isEmpty {
            let list = formatFileList(outcome.rollbackFailedFileNames)
            warnings.append("\(AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")) (\(list))")
        } else if ownRepaired == false || !relatedRepaired || plans.related.skippedAmbiguousLinks > 0 {
            var affected = relatedOutcome?.affectedFileNames ?? []
            affected.append(contentsOf: plans.related.ambiguousLinkFileNames)
            let list = formatFileList(affected)
            let base = AppLanguage.current.text("Path changed, but some related links could not be preserved. Review affected notes.")
            warnings.append(list.isEmpty ? base : "\(base) (\(list))")
        } else if skippedLinkSources > 0 {
            let list = formatFileList(plans.related.skippedFileNames)
            let base = AppLanguage.current.text("Path changed. Some cloud-only or unavailable notes were not checked for links.")
            warnings.append(list.isEmpty ? "\(base) (\(skippedLinkSources))" : "\(base) (\(skippedLinkSources): \(list))")
        } else if plans.own?.hasChanges == true || !plans.related.edits.isEmpty {
            warnings.append(AppLanguage.current.text("Path changed and related links were updated."))
        }

        if historyRelocationFailed {
            warnings.append(AppLanguage.current.text("Version history could not be moved with this item."))
        }

        return warnings.isEmpty ? nil : warnings.joined(separator: " ")
    }

    static func prepareRelocationLinks(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        root: URL,
        fileIndex: WorkspaceFileIndexSnapshot
    ) async -> Result<PreparedLinks, Error> {
        do {
            let own = isDirectory ? nil
                : try await WorkspaceLinkRelocation.prepare(from: target, to: destination, root: root, fileIndex: fileIndex)
            let related = try await WorkspaceLinkRelocation.prepareRelatedSources(
                from: target, to: destination, movingIsDirectory: isDirectory, root: root, fileIndex: fileIndex
            )
            return .success(PreparedLinks(own: own, related: related))
        } catch {
            return .failure(error)
        }
    }

    static func prepareDirtySessionsForRelocation(
        target: URL,
        root: URL,
        sessions: [DocumentSession],
        decision: NotesModel.UnsavedNoteDecision?
    ) async -> (snapshot: SecondarySnapshot, errorMessage: String?)? {
        for session in sessions {
            guard let url = session.fileURL?.standardizedFileURL,
                  session.isDirty else { continue }
            let insideTarget = isInside(url, item: target)
            let insideRoot = isInside(url, item: root)
            guard insideTarget || insideRoot else { continue }

            if insideTarget, let decision {
                switch decision {
                case .save:
                    let result = await DocumentSessionPersistence.flush(session)
                    if let message = DualPaneTransitionCoordinator.errorMessage(for: result, language: .current) {
                        return (SecondarySnapshot(revisionsBySessionID: [:]), message)
                    }
                    if session.isDirty {
                        return nil
                    }
                case .discard:
                    break
                case .cancel:
                    return nil
                }
                continue
            }

            if decision == nil || decision == .save {
                let result = await DocumentSessionPersistence.flush(session)
                if insideTarget {
                    if let message = DualPaneTransitionCoordinator.errorMessage(for: result, language: .current) {
                        return (SecondarySnapshot(revisionsBySessionID: [:]), message)
                    }
                    if session.isDirty {
                        return nil
                    }
                }
            }
        }

        var revisions: [UUID: UInt64] = [:]
        for session in sessions {
            revisions[session.id] = session.revision
        }
        return (SecondarySnapshot(revisionsBySessionID: revisions), nil)
    }

    static func flushDirtySessionsInsideTarget(
        target: URL,
        sessions: [DocumentSession]
    ) async -> (revisionsBySessionID: [UUID: UInt64], errorMessage: String?) {
        for session in sessions {
            guard let url = session.fileURL?.standardizedFileURL,
                  isInside(url, item: target),
                  session.isDirty else { continue }
            let result = await DocumentSessionPersistence.flush(session)
            if let message = DualPaneTransitionCoordinator.errorMessage(for: result, language: .current) {
                return ([:], message)
            }
            if session.isDirty {
                return ([:], AppLanguage.current.text("Save or resolve the current note before changing this path because one of its links must be updated."))
            }
        }
        var revisions: [UUID: UInt64] = [:]
        for session in sessions {
            revisions[session.id] = session.revision
        }
        return (revisions, nil)
    }

    static func verifySessionsUnchangedForCopy(
        target: URL,
        sessions: [DocumentSession],
        recordedRevisions: [UUID: UInt64]
    ) -> Bool {
        for session in sessions {
            guard let url = session.fileURL?.standardizedFileURL,
                  isInside(url, item: target) else { continue }
            if session.isDirty || recordedRevisions[session.id] != session.revision {
                return false
            }
        }
        return true
    }

    static func verifySessionsUnchanged(
        target: URL,
        relatedEdits: [WorkspaceLinkRelocation.RelatedEdit],
        sessions: [DocumentSession],
        snapshot: SecondarySnapshot,
        decision: NotesModel.UnsavedNoteDecision?
    ) -> String? {
        let relatedSources = Set(relatedEdits.map { $0.source.standardizedFileURL })
        for session in sessions {
            guard let url = session.fileURL?.standardizedFileURL else { continue }
            let isTarget = isInside(url, item: target)
            let isRelated = relatedSources.contains(url)
            guard isTarget || isRelated else { continue }

            if isTarget && decision == .discard && session.revision == snapshot.revisionsBySessionID[session.id] {
                continue
            }
            if session.isDirty {
                return AppLanguage.current.text("Save or resolve the current note before changing this path because one of its links must be updated.")
            }
            if snapshot.revisionsBySessionID[session.id] != session.revision {
                return AppLanguage.current.text("The file changed while preparing the path change. Try again.")
            }
        }
        return nil
    }

    static func syncSessionsAfterRelocation(
        from target: URL,
        to destination: URL,
        sessions: [DocumentSession],
        ownPrepared: WorkspaceLinkRelocation.Prepared?,
        ownRepaired: Bool?,
        relatedPlan: WorkspaceLinkRelocation.RelatedPlan,
        relatedRepaired: Bool
    ) {
        let targetStd = target.standardizedFileURL
        let destinationStd = destination.standardizedFileURL

        for session in sessions {
            guard let currentURL = session.fileURL?.standardizedFileURL else { continue }

            if currentURL == targetStd {
                if let ownPrepared, ownRepaired == true {
                    if ownPrepared.hasChanges {
                        session.reset(
                            to: destinationStd,
                            content: ownPrepared.updated,
                            textEncoding: ownPrepared.encoding,
                            lineEnding: ownPrepared.lineEnding
                        )
                    } else if session.isDirty {
                        session.reset(
                            to: destinationStd,
                            content: ownPrepared.original,
                            textEncoding: ownPrepared.encoding,
                            lineEnding: ownPrepared.lineEnding
                        )
                    } else {
                        session.replacePath(targetStd, with: destinationStd)
                    }
                    continue
                }
                if session.isDirty,
                   let decoded = WorkspaceFiles.readDecodedMarkdownSync(at: destinationStd) {
                    session.reset(
                        to: destinationStd,
                        content: decoded.textNormalizedLF,
                        textEncoding: decoded.encoding,
                        lineEnding: decoded.originalLineEnding
                    )
                    continue
                }
                session.replacePath(targetStd, with: destinationStd)
                continue
            }

            if relatedRepaired,
               let edit = relatedPlan.edits.first(where: { $0.source.standardizedFileURL == currentURL }),
               !session.isDirty {
                session.reset(
                    to: edit.destination.standardizedFileURL,
                    content: edit.updated,
                    textEncoding: edit.encoding,
                    lineEnding: edit.lineEnding
                )
                continue
            }

            if isInside(currentURL, item: targetStd) {
                session.replacePath(targetStd, with: destinationStd)
            }
        }
    }

    struct RelocationApplyResult: Sendable {
        let ownRepaired: Bool?
        let relatedOutcome: WorkspaceLinkRelocation.ApplyOutcome
        let historyFailed: Bool
    }

    struct CopyApplyResult: Sendable {
        let directRepaired: Bool?
        let folderOutcome: WorkspaceLinkRelocation.ApplyOutcome?
    }

    static func applyRelocationLinksAndHistory(
        from target: URL,
        to destination: URL,
        isDirectory: Bool,
        workspaceRoot: URL?,
        plans: PreparedLinks
    ) async -> RelocationApplyResult {
        let ownPlan = plans.own
        let relatedPlan = plans.related
        return await Task.detached(priority: .userInitiated) {
            let ownRepaired = ownPlan.map { WorkspaceLinkRelocation.apply($0, to: destination) }
            let relatedOutcome = WorkspaceLinkRelocation.applyWithDiagnostics(relatedPlan)
            var historyFailed = false
            if let workspaceRoot {
                do {
                    _ = try LeafspanDocumentVersionHistory.relocateHistory(
                        from: target,
                        to: destination,
                        workspaceRoot: workspaceRoot,
                        isDirectory: isDirectory
                    )
                } catch {
                    historyFailed = true
                    NSLog(
                        "[NotesModel] Version history relocation failed (%@ -> %@): %@",
                        target.path,
                        destination.path,
                        error.localizedDescription
                    )
                }
            }
            return RelocationApplyResult(
                ownRepaired: ownRepaired,
                relatedOutcome: relatedOutcome,
                historyFailed: historyFailed
            )
        }.value
    }

    static func applyCopyLinks(
        to destination: URL,
        directRepair: WorkspaceLinkRelocation.Prepared?,
        folderRepair: WorkspaceLinkRelocation.RelatedPlan?
    ) async -> CopyApplyResult {
        await Task.detached(priority: .userInitiated) {
            let directRepaired = directRepair.map { WorkspaceLinkRelocation.apply($0, to: destination) }
            let folderOutcome = folderRepair.map(WorkspaceLinkRelocation.applyWithDiagnostics)
            return CopyApplyResult(directRepaired: directRepaired, folderOutcome: folderOutcome)
        }.value
    }

    static func copyStatusMessage(
        directRepair: WorkspaceLinkRelocation.Prepared?,
        folderRepair: WorkspaceLinkRelocation.RelatedPlan?,
        applyResult: CopyApplyResult
    ) -> String? {
        let skippedLinkSources = (folderRepair?.skippedCloudFiles ?? 0)
            + (folderRepair?.skippedUnavailableFiles ?? 0)
        if applyResult.directRepaired == false || applyResult.folderOutcome?.succeeded == false {
            let base = AppLanguage.current.text("Copied, but some links could not be preserved. Review the copy.")
            let list = formatFileList(applyResult.folderOutcome?.affectedFileNames ?? [])
            return list.isEmpty ? base : "\(base) (\(list))"
        }
        if skippedLinkSources > 0 {
            let base = AppLanguage.current.text("Copied. Some cloud-only or unavailable notes were not checked for relative links.")
            let list = formatFileList(folderRepair?.skippedFileNames ?? [])
            return list.isEmpty ? "\(base) (\(skippedLinkSources))" : "\(base) (\(skippedLinkSources): \(list))"
        }
        if directRepair != nil || !(folderRepair?.edits.isEmpty ?? true) {
            return AppLanguage.current.text("Copied and related links were updated.")
        }
        return nil
    }

    private static func isInside(_ url: URL, item: URL) -> Bool {
        let lhs = url.standardizedFileURL.path
        let rhs = item.standardizedFileURL.path
        return lhs == rhs || lhs.hasPrefix(rhs + "/")
    }
}
