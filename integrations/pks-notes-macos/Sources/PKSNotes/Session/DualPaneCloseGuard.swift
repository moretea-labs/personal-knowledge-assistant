import AppKit
import Foundation
import LeafspanShared

/// Coordinates unsaved-draft protection across both primary (`NotesModel`) and secondary
/// (`DocumentSession`) split-pane documents during window close, app quit, and pane closure.
enum DualPaneCloseGuard {
    @MainActor
    static func isWindowDocumentEdited(
        primaryDirty: Bool,
        secondarySession: DocumentSession?
    ) -> Bool {
        primaryDirty || (secondarySession?.isDirty == true)
    }

    static func unsavedChangesInformativeText(
        title: String,
        language: AppLanguage
    ) -> String {
        switch language.resolved {
        case .simplifiedChinese:
            return "离开此笔记前保存对「\(title)」的更改？"
        case .japanese:
            return "このメモを閉じる前に「\(title)」への変更を保存しますか？"
        case .english, .system:
            return "Save changes to \(title) before leaving this note?"
        }
    }

    @MainActor
    static func confirmClosingSecondarySession(
        _ session: DocumentSession?,
        decision: NotesModel.UnsavedNoteDecision? = nil,
        language: AppLanguage = .current
    ) -> Bool {
        guard let session, session.isDirty else { return true }
        if decision == nil, DocumentSessionPersistence.flushSync(session).succeeded {
            return true
        }
        let selectedDecision: NotesModel.UnsavedNoteDecision
        if let decision {
            selectedDecision = decision
        } else {
            let alert = NSAlert()
            alert.messageText = language.text("Unsaved Markdown changes")
            alert.informativeText = unsavedChangesInformativeText(
                title: session.displayTitle,
                language: language
            )
            alert.addButton(withTitle: language.text("Save"))
            alert.addButton(withTitle: language.text("Cancel"))
            alert.addButton(withTitle: language.text("Discard Changes"))
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                selectedDecision = .save
            case .alertThirdButtonReturn:
                selectedDecision = .discard
            default:
                selectedDecision = .cancel
            }
        }
        switch selectedDecision {
        case .save:
            _ = DocumentSessionPersistence.flushSync(session)
            return !session.isDirty
        case .discard:
            return true
        case .cancel:
            return false
        }
    }

    @MainActor
    static func confirmClosing(
        model: NotesModel?,
        secondarySessions: [DocumentSession],
        decision: NotesModel.UnsavedNoteDecision? = nil,
        language: AppLanguage = .current
    ) -> Bool {
        if let model, !model.confirmClosingNote(decision: decision) {
            return false
        }
        var seenIDs = Set<ObjectIdentifier>()
        for session in secondarySessions {
            let id = ObjectIdentifier(session)
            guard seenIDs.insert(id).inserted else { continue }
            guard confirmClosingSecondarySession(
                session,
                decision: decision,
                language: language
            ) else {
                return false
            }
        }
        return true
    }
}

/// Coordinates safe, race-free transitions (swap & promote) between primary and secondary panes.
@MainActor
enum DualPaneTransitionCoordinator {
    static func errorMessage(
        for flushResult: DocumentSessionPersistence.FlushResult,
        language: AppLanguage
    ) -> String? {
        switch flushResult {
        case .saved:
            return nil
        case .unavailable:
            return language.text("The file changed outside Leafspan. Reopen it before saving to avoid overwriting edits.")
        case .failed(let error):
            return "\(language.text("Save failed")): \(error)"
        }
    }

    static func secondaryContentForSwappedPrimary(
        oldPrimaryURL: URL,
        primarySelectedURL: URL?,
        primaryDraft: String,
        primaryEncoding: LeafspanTextEncodingKind,
        primaryLineEnding: LeafspanLineEnding,
        primaryReadingMode: ReadingMode
    ) -> SecondaryPaneContent? {
        let std = oldPrimaryURL.standardizedFileURL
        let ext = std.pathExtension.lowercased()
        if ["md", "markdown", "txt"].contains(ext) {
            guard primarySelectedURL?.standardizedFileURL == std else {
                return nil
            }
            return .markdown(
                DocumentSession(
                    fileURL: std,
                    draft: primaryDraft,
                    textEncoding: primaryEncoding,
                    lineEnding: primaryLineEnding,
                    readingMode: primaryReadingMode == .edit ? .edit : .read
                )
            )
        }
        if ext == "pdf" {
            return .pdf(std)
        }
        if ext == "leafnote" {
            return .leafnote(std)
        }
        if WorkspaceFiles.isSupportedImage(std) {
            return .image(std)
        }
        return nil
    }

    static func canOpenInPrimary(_ url: URL, model: NotesModel) -> Bool {
        let std = url.standardizedFileURL
        guard let root = model.root, WorkspaceFiles.contains(std, in: root) else {
            return false
        }
        var info = Darwin.stat()
        guard std.path.withCString({ Darwin.lstat($0, &info) }) == 0 else {
            return false
        }
        let kind = info.st_mode & mode_t(S_IFMT)
        return kind == mode_t(S_IFREG) || (kind == mode_t(S_IFDIR) && WorkspaceFiles.isOpaqueDocumentPackage(std))
    }

    static func resolvedSecondaryPDFNavigation(
        newSecondary: SecondaryPaneContent,
        oldPrimaryURL: URL,
        primaryPDFPage: Int?,
        primaryPDFAnchor: PDFSourceAnchor?,
        existingNavigation: (url: URL, page: Int?, anchor: PDFSourceAnchor?, sequence: Int)?
    ) -> (url: URL, page: Int?, anchor: PDFSourceAnchor?, sequence: Int)? {
        if case .pdf(let pdfURL) = newSecondary {
            if primaryPDFAnchor != nil || primaryPDFPage != nil {
                let nextSeq = (existingNavigation?.sequence ?? 0) &+ 1
                return (url: pdfURL, page: primaryPDFPage, anchor: primaryPDFAnchor, sequence: nextSeq)
            }
            return existingNavigation?.url == pdfURL ? existingNavigation : nil
        }
        return existingNavigation?.url == oldPrimaryURL ? existingNavigation : nil
    }

    @discardableResult
    static func swapPrimaryAndSecondary(
        model: NotesModel,
        currentPrimaryURL: URL?,
        secondaryPane: SecondaryPaneContent?,
        primaryReadingMode: ReadingMode,
        language: AppLanguage,
        applySwappedSecondary: (SecondaryPaneContent, URL) -> Void
    ) async -> Bool {
        guard let oldPrimaryURL = currentPrimaryURL?.standardizedFileURL,
              let oldSecondaryURL = secondaryPane?.fileURL?.standardizedFileURL,
              oldPrimaryURL != oldSecondaryURL else {
            return false
        }

        if model.isDirty {
            guard await model.saveAsync(), !model.isDirty else {
                return false
            }
        }
        if let existingSession = secondaryPane?.markdownSession, existingSession.isDirty {
            let flushResult = await DocumentSessionPersistence.flush(existingSession)
            if let message = errorMessage(for: flushResult, language: language) {
                model.message = message
                return false
            }
        }

        guard canOpenInPrimary(oldSecondaryURL, model: model) else {
            model.message = language.text("The original file is no longer available.")
            return false
        }

        guard let newSecondary = secondaryContentForSwappedPrimary(
            oldPrimaryURL: oldPrimaryURL,
            primarySelectedURL: model.selected,
            primaryDraft: model.draft,
            primaryEncoding: model.savedTextEncoding,
            primaryLineEnding: model.savedLineEnding,
            primaryReadingMode: primaryReadingMode
        ) else {
            return false
        }

        // Update the secondary pane directly BEFORE calling model.openFile so an async
        // Markdown load in primary never leaves currentPrimaryURL pointing at oldPrimaryURL
        // (which previously caused openSecondaryFile to drop the right pane) and never
        // triggers selectedNoteChanged duplicate closure against oldSecondaryURL.
        applySwappedSecondary(newSecondary, oldPrimaryURL)
        model.openFile(oldSecondaryURL, navigationDecision: .discard)
        return true
    }

    @discardableResult
    static func promoteSecondary(
        model: NotesModel,
        currentPrimaryURL: URL?,
        secondaryPane: SecondaryPaneContent?,
        language: AppLanguage,
        closeSecondary: () -> Void
    ) async -> Bool {
        guard let targetURL = secondaryPane?.fileURL?.standardizedFileURL else {
            closeSecondary()
            return false
        }

        if let session = secondaryPane?.markdownSession, session.isDirty {
            let flushResult = await DocumentSessionPersistence.flush(session)
            if let message = errorMessage(for: flushResult, language: language) {
                model.message = message
                return false
            }
        }

        if currentPrimaryURL?.standardizedFileURL != targetURL {
            guard model.confirmLeavingNote() else {
                return false
            }
        }

        closeSecondary()
        model.openFile(targetURL, navigationDecision: .discard)
        return true
    }
}
