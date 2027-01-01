import LeafspanShared
import PDFKit
import SwiftUI
import UIKit

extension IPadPDFDocumentHelpers {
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

    static func highlightAnchor(for item: IPadPDFHighlightItem) -> LeafspanPDFSourceAnchor? {
        item.annotation.type == "Text"
            ? nil
            : IPadPDFAnchorHelper.sourceAnchor(for: item.page, bounds: item.annotation.bounds, pageNumber: item.pageNumber)
    }

    static func highlightsMarkdown(
        highlights: [IPadPDFHighlightItem],
        url: URL,
        workspaceRoot: URL?
    ) -> String {
        highlights.map { item in
            formattedCitation(
                url: url,
                workspaceRoot: workspaceRoot,
                excerpt: item.excerpt,
                pageNumber: item.pageNumber,
                anchor: highlightAnchor(for: item)
            )
        }.joined(separator: "\n\n")
    }

    static func highlightDigestEntries(
        highlights: [IPadPDFHighlightItem],
        url: URL,
        workspaceRoot: URL?
    ) -> [LeafspanPDFHighlightDigestEntry] {
        highlights.map { item in
            let link = formattedCitation(
                url: url,
                workspaceRoot: workspaceRoot,
                excerpt: nil,
                pageNumber: item.pageNumber,
                anchor: highlightAnchor(for: item)
            )
            return LeafspanPDFHighlightDigestEntry(
                id: item.id,
                pageNumber: item.pageNumber,
                kind: LeafspanPDFHighlightKind(annotationType: item.annotation.type),
                excerpt: item.excerpt,
                note: item.noteContents,
                citationLink: link
            )
        }
    }

    static func resolvedDigestLanguage(
        bundleLocalizations: [String] = Bundle.main.preferredLocalizations,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> LeafspanStudyLanguage {
        LeafspanStudyLanguage.resolve(preferredLanguages: bundleLocalizations + preferredLanguages)
    }

    enum DigestExportPreparation: Equatable {
        case cloudUnavailable
        case write(url: URL, markdown: String)
        case needsResolution(existingURL: URL, newCopyURL: URL, isCloudPlaceholder: Bool, markdown: String)
    }

    static func prepareDigestExport(
        pdfURL: URL,
        entries: [LeafspanPDFHighlightDigestEntry],
        bundleLocalizations: [String] = Bundle.main.preferredLocalizations,
        preferredLanguages: [String] = Locale.preferredLanguages,
        fileManager: FileManager = .default
    ) -> DigestExportPreparation {
        let language = resolvedDigestLanguage(
            bundleLocalizations: bundleLocalizations,
            preferredLanguages: preferredLanguages
        )
        let title = pdfURL.deletingPathExtension().lastPathComponent
        let markdown = LeafspanPDFHighlightDigestFormatter.markdown(
            title: title,
            entries: entries,
            includeNotes: true,
            language: language
        )
        switch LeafspanPDFHighlightDigestFormatter.resolveDigestDestination(for: pdfURL, fileManager: fileManager) {
        case .cloudUnavailable:
            return .cloudUnavailable
        case .writeDirect(let destURL):
            return .write(url: destURL, markdown: markdown)
        case .existingConflict(let existingURL, let newCopyURL, let isCloudPlaceholder):
            return .needsResolution(
                existingURL: existingURL,
                newCopyURL: newCopyURL,
                isCloudPlaceholder: isCloudPlaceholder,
                markdown: markdown
            )
        }
    }

    static func reconciledReviewSession(
        _ existing: LeafspanPDFHighlightReviewSession?,
        entries: [LeafspanPDFHighlightDigestEntry]
    ) -> LeafspanPDFHighlightReviewSession {
        guard var session = existing else {
            return LeafspanPDFHighlightReviewSession(entries: entries)
        }
        session.reconciled(with: entries)
        return session
    }

    private static func isEvictedOrDataless(_ url: URL) -> Bool {
        LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url)
            || LeafspanCloudFileInspector.isDataless(url)
    }

    static func createStudyNote(
        for pdfURL: URL,
        isEvicted: (URL) -> Bool = isEvictedOrDataless
    ) throws -> URL {
        let note = IPadPDFStudyNoteActionSupport.defaultMarkdownStudyNoteURL(for: pdfURL)
        let title = pdfURL.deletingPathExtension().lastPathComponent
        guard !LeafspanPathSecurity.isSymbolicLink(at: note) else {
            throw LeafspanPathSecurityError.symlinkDetected(note.path)
        }
        guard !isEvicted(note) else {
            throw IPadPDFStudyNoteCreationError.cloudUnavailable
        }
        if !FileManager.default.fileExists(atPath: note.path) {
            let markdown = "# " + title + "\n\n"
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: note)
        }
        return note
    }

    static func createStudyNoteAsync(
        for pdfURL: URL,
        isEvicted: @escaping @Sendable (URL) -> Bool = isEvictedOrDataless
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try createStudyNote(for: pdfURL, isEvicted: isEvicted)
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
        document: PDFDocument?,
        pdfURL: URL,
        workspaceRoot: URL?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english,
        isEvicted: (URL) -> Bool = {
            LeafspanCloudFileInspector.hasEvictedPlaceholder(at: $0)
                || LeafspanCloudFileInspector.isDataless($0)
        }
    ) throws -> URL {
        if isEvicted(pdfURL) {
            throw IPadPDFMindMapCreationError.cloudUnavailable
        }
        guard let document else {
            throw IPadPDFMindMapCreationError.unreadable
        }
        guard !document.isLocked else {
            throw IPadPDFMindMapCreationError.passwordProtected
        }
        guard document.pageCount > 0 else {
            throw IPadPDFMindMapCreationError.unreadable
        }
        let inputs = LeafspanPDFMindMapProjector.extractProjectionInputs(
            from: document,
            pdfURL: pdfURL,
            workspaceRoot: workspaceRoot,
            options: options
        )
        return try createMindMapFromPDFInputs(
            inputs,
            pdfURL: pdfURL,
            workspaceRoot: workspaceRoot,
            sidecarRecords: sidecarRecords,
            options: options,
            language: language
        )
    }

    static func createMindMapFromPDFInputs(
        _ inputs: LeafspanPDFMindMapInputs,
        pdfURL: URL,
        workspaceRoot: URL?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english
    ) throws -> URL {
        let directory = pdfURL.deletingLastPathComponent()
        let projected = LeafspanPDFMindMapProjector.project(
            inputs: inputs,
            pdfURL: pdfURL,
            workspaceRoot: workspaceRoot,
            sidecarRecords: sidecarRecords,
            options: options,
            outputDirectory: directory,
            language: language
        )
        let stem = projected.suggestedFilename.hasSuffix(".md")
            ? String(projected.suggestedFilename.dropLast(3))
            : projected.suggestedFilename
        return try LeafspanCoordinatedFileIO.writeUniqueExclusive(
            Data(projected.markdown.utf8),
            directory: directory,
            baseName: stem
        )
    }

    @MainActor
    static func createMindMapFromPDFAsync(
        document: PDFDocument?,
        pdfURL: URL,
        workspaceRoot: URL?,
        sidecarRecords: [LeafspanPDFStudyRecord]? = nil,
        options: LeafspanPDFMindMapProjectionOptions = .init(),
        language: LeafspanStudyLanguage = .english,
        isEvicted: @escaping @Sendable (URL) -> Bool = {
            LeafspanCloudFileInspector.hasEvictedPlaceholder(at: $0)
                || LeafspanCloudFileInspector.isDataless($0)
        }
    ) async throws -> URL {
        let isLocked = document?.isLocked == true
        let inputs: LeafspanPDFMindMapInputs? = if let document, !document.isLocked, document.pageCount > 0 {
            LeafspanPDFMindMapProjector.extractProjectionInputs(
                from: document,
                pdfURL: pdfURL,
                workspaceRoot: workspaceRoot,
                options: options
            )
        } else {
            nil
        }
        return try await Task.detached(priority: .userInitiated) {
            if isEvicted(pdfURL) {
                throw IPadPDFMindMapCreationError.cloudUnavailable
            }
            if isLocked {
                throw IPadPDFMindMapCreationError.passwordProtected
            }
            guard let inputs else {
                throw IPadPDFMindMapCreationError.unreadable
            }
            let resolvedSidecar = sidecarRecords ?? LeafspanPDFAnnotationInterop.loadSidecarRecords(
                for: pdfURL,
                in: workspaceRoot
            )
            return try createMindMapFromPDFInputs(
                inputs,
                pdfURL: pdfURL,
                workspaceRoot: workspaceRoot,
                sidecarRecords: resolvedSidecar,
                options: options,
                language: language
            )
        }.value
    }

    static func createHandwrittenStudyNote(
        for pdfURL: URL,
        isEvicted: @Sendable (URL) -> Bool = isEvictedOrDataless
    ) async throws -> URL {
        let noteURL = IPadPDFStudyNoteActionSupport.defaultHandwrittenStudyNoteURL(for: pdfURL)
        guard !LeafspanPathSecurity.isSymbolicLink(at: noteURL) else {
            throw LeafspanPathSecurityError.symlinkDetected(noteURL.path)
        }
        guard !isEvicted(noteURL) else {
            throw IPadPDFStudyNoteCreationError.cloudUnavailable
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

/// Errors surfaced when creating or opening a PDF companion study note on iPad.
enum IPadPDFStudyNoteCreationError: LocalizedError, Equatable {
    case cloudUnavailable

    var errorDescription: String? {
        switch self {
        case .cloudUnavailable:
            return String(localized: "This note is in iCloud Drive and not downloaded yet.")
        }
    }
}

/// Errors surfaced when projecting a PDF into a Markdown Mind Map on iPad.
enum IPadPDFMindMapCreationError: LocalizedError, Equatable {
    case cloudUnavailable
    case passwordProtected
    case unreadable

    var errorDescription: String? {
        switch self {
        case .cloudUnavailable:
            return String(localized: "PDF is in iCloud Drive and not downloaded yet.")
        case .passwordProtected:
            return String(localized: "This PDF is password-protected.")
        case .unreadable:
            return String(localized: "Could not read this PDF document.")
        }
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

struct IPadPDFTransientUIResetResult: Equatable {
    var showsHighlights: Bool
    var showsSearch: Bool
    var showsDictation: Bool
    var showsPageManager: Bool
    var showsExportSheet: Bool
    var showsHighlightReview: Bool
    var isChoosingStudyNote: Bool
    var isPDFInkMode: Bool
    var isRegionExcerptMode: Bool
    var editingPDFNoteText: String
    var studyNoteError: String?
    var hasEditingNoteTarget: Bool
    var hasHighlightRequest: Bool

    static let cleared = IPadPDFTransientUIResetResult(
        showsHighlights: false,
        showsSearch: false,
        showsDictation: false,
        showsPageManager: false,
        showsExportSheet: false,
        showsHighlightReview: false,
        isChoosingStudyNote: false,
        isPDFInkMode: false,
        isRegionExcerptMode: false,
        editingPDFNoteText: "",
        studyNoteError: nil,
        hasEditingNoteTarget: false,
        hasHighlightRequest: false
    )
}

enum IPadPDFTransientUIResetPolicy {
    static func resetAll(
        showsHighlights: inout Bool,
        showsSearch: inout Bool,
        showsDictation: inout Bool,
        showsPageManager: inout Bool,
        showsExportSheet: inout Bool,
        showsHighlightReview: inout Bool,
        isChoosingStudyNote: inout Bool,
        isPDFInkMode: inout Bool,
        isRegionExcerptMode: inout Bool,
        editingPDFNoteTarget: inout IPadPDFNoteDraft?,
        editingPDFNoteText: inout String,
        studyNoteError: inout String?,
        highlightRequest: inout IPadPDFHighlightRequest?
    ) {
        IPadPDFModalCoordinationPolicy.resetAll(
            showsHighlights: &showsHighlights,
            showsSearch: &showsSearch,
            showsDictation: &showsDictation
        )
        showsPageManager = false
        showsExportSheet = false
        showsHighlightReview = false
        isChoosingStudyNote = false
        isPDFInkMode = false
        isRegionExcerptMode = false
        editingPDFNoteTarget = nil
        editingPDFNoteText = ""
        studyNoteError = nil
        highlightRequest = nil
    }
}

enum IPadPDFStudyNoteActionSupport {
    static func defaultMarkdownStudyNoteURL(for pdfURL: URL) -> URL {
        let directory = pdfURL.deletingLastPathComponent()
        let title = pdfURL.deletingPathExtension().lastPathComponent
        return directory.appendingPathComponent(title + " - Notes.md")
    }

    static func defaultHandwrittenStudyNoteURL(for pdfURL: URL) -> URL {
        let directory = pdfURL.deletingLastPathComponent()
        let title = pdfURL.deletingPathExtension().lastPathComponent
        return directory.appendingPathComponent(title + " - Notes.leafnote")
    }

    static func studyNoteDocument(for noteURL: URL) -> LeafspanDocument {
        LeafspanDocument(
            url: noteURL,
            kind: noteURL.pathExtension.lowercased() == "leafnote" ? .handwritten : .markdown
        )
    }

    @MainActor
    static func performWithUnlockedNote(
        at noteURL: URL?,
        appLock: IPadAppLockController,
        sourcePDFURL: URL? = nil,
        onDenied: (@MainActor () -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        let isSourceAllowed: @MainActor () -> Bool = {
            !appLock.isLocked && (sourcePDFURL.map { !appLock.isNoteContentProtected($0) } ?? true)
        }
        guard isSourceAllowed() else { return }
        guard let noteURL, appLock.isNoteContentProtected(noteURL) else {
            action()
            return
        }
        let expectedEpoch = appLock.protectionEpoch
        appLock.performAfterUnlock(
            for: studyNoteDocument(for: noteURL),
            onDenied: { _ in
                guard isSourceAllowed() else { return }
                onDenied?()
            },
            action: {
                guard isSourceAllowed(),
                      appLock.protectionEpoch == expectedEpoch,
                      !appLock.isNoteContentProtected(noteURL) else {
                    return
                }
                action()
            }
        )
    }

    @MainActor
    static func performWithOneShotNoteAuthorization(
        at noteURL: URL?,
        appLock: IPadAppLockController,
        reason: String,
        onDenied: (@MainActor () -> Void)? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        guard let noteURL, appLock.isNoteContentProtected(noteURL) else {
            action()
            return
        }
        let expectedEpoch = appLock.protectionEpoch
        Task { @MainActor in
            guard await appLock.authorizeProtectedAction([noteURL], reason: reason),
                  !appLock.isLocked,
                  appLock.protectionEpoch == expectedEpoch else {
                onDenied?()
                return
            }
            action()
        }
    }

    static func writeDigestMarkdownSafely(
        _ markdown: String,
        to digestURL: URL
    ) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            let target = digestURL.standardizedFileURL
            guard !LeafspanPathSecurity.isSymbolicLink(at: target),
                  !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target),
                  !LeafspanCloudFileInspector.isDataless(target) else {
                return false
            }
            return (try? LeafspanCoordinatedFileIO.coordinatedWrite(Data(markdown.utf8), to: target)) != nil
        }.value
    }

    @MainActor
    static func requestDigestExport(
        pdfURL: URL,
        workspaceRoot: URL?,
        annotations: IPadPDFAnnotationSession,
        appLock: IPadAppLockController,
        workspace: IPadWorkspaceCoordinator,
        onConflict: (IPadPendingDigestConflict) -> Void
    ) {
        guard !IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
            pdfURL,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        ) else { return }
        let entries = IPadPDFDocumentHelpers.highlightDigestEntries(
            highlights: annotations.highlights,
            url: pdfURL,
            workspaceRoot: workspaceRoot
        )
        guard !entries.isEmpty else { return }
        switch IPadPDFDocumentHelpers.prepareDigestExport(pdfURL: pdfURL, entries: entries) {
        case .cloudUnavailable:
            annotations.showStatus(String(localized: "PDF is in iCloud Drive and not downloaded yet."))
        case .write(let digestURL, let markdown):
            _ = exportDigestMarkdown(
                markdown,
                to: digestURL,
                sourcePDFURL: pdfURL,
                appLock: appLock,
                workspace: workspace,
                annotations: annotations
            )
        case .needsResolution(let existingURL, let newCopyURL, let isCloudPlaceholder, let markdown):
            onConflict(
                IPadPendingDigestConflict(
                    existingURL: existingURL,
                    newCopyURL: newCopyURL,
                    isCloudPlaceholder: isCloudPlaceholder,
                    markdown: markdown
                )
            )
        }
    }

    @MainActor
    @discardableResult
    static func exportDigestMarkdown(
        _ markdown: String,
        to digestURL: URL,
        sourcePDFURL: URL? = nil,
        appLock: IPadAppLockController,
        workspace: IPadWorkspaceCoordinator,
        annotations: IPadPDFAnnotationSession
    ) -> Task<Void, Never>? {
        if let sourcePDFURL,
           IPadLockedNotePrivacyPolicy.isDocumentAccessProtected(
               sourcePDFURL,
               isAppLocked: appLock.isLocked,
               protectedPaths: appLock.contentProtectedNotePaths
           ) {
            return nil
        }
        let expectedRoot = workspace.root?.standardizedFileURL
        let expectedEpoch = appLock.protectionEpoch
        var spawnedTask: Task<Void, Never>?
        let title = digestURL.deletingPathExtension().lastPathComponent
        let reason = String(format: String(localized: "Unlock “%@” to view its contents."), title)
        performWithOneShotNoteAuthorization(at: digestURL, appLock: appLock, reason: reason) {
            guard !appLock.isLocked,
                  appLock.protectionEpoch == expectedEpoch,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                  sourcePDFURL.map({ !appLock.isNoteContentProtected($0) }) ?? true else { return }
            spawnedTask = Task { @MainActor in
                guard await writeDigestMarkdownSafely(markdown, to: digestURL) else {
                    if !Task.isCancelled,
                       !appLock.isLocked,
                       appLock.protectionEpoch == expectedEpoch,
                       LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
                       sourcePDFURL.map({ !appLock.isNoteContentProtected($0) }) ?? true {
                        annotations.showStatus(String(localized: "Unable to export study digest."))
                    }
                    return
                }
                if let sourcePDFURL {
                    appLock.inheritLockIfSourceLocked(sourceURL: sourcePDFURL, destinationURL: digestURL)
                }
                guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
                workspace.refresh()
                guard !appLock.isLocked,
                      sourcePDFURL.map({ !appLock.isNoteContentProtected($0) }) ?? true,
                      !appLock.isNoteContentProtected(digestURL) else { return }
                workspace.selectDocument(at: digestURL)
                annotations.showStatus(
                    String(format: String(localized: "Exported digest to %@"), digestURL.lastPathComponent)
                )
            }
        }
        return spawnedTask
    }

    @MainActor
    static func performCreateOrOpenStudyNote(
        pdfURL: URL,
        kind: LeafspanDocumentKind,
        initialMode: LeafspanDocumentPresentationMode? = nil,
        existingTargetURL: URL? = nil,
        workspace: IPadWorkspaceCoordinator,
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController,
        onChooseStudyNote: (URL) -> Void,
        onError: (String) -> Void,
        create: () async throws -> URL
    ) async -> URL? {
        guard !appLock.isLocked, !appLock.isNoteContentProtected(pdfURL) else { return nil }
        let expectedRoot = workspace.root?.standardizedFileURL
        let existedBefore = existingTargetURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        do {
            let noteURL = try await create()
            if !existedBefore {
                appLock.inheritLockIfSourceLocked(sourceURL: pdfURL, destinationURL: noteURL)
            }
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return nil }
            if workspace.document(at: noteURL) == nil {
                workspace.registerCreatedDocument(at: noteURL, kind: kind, selectImmediately: false)
            }
            guard !appLock.isLocked, !appLock.isNoteContentProtected(pdfURL) else { return nil }
            if let initialMode, !appLock.isNoteContentProtected(noteURL) {
                let targetDoc = workspace.document(at: noteURL) ?? LeafspanDocument(url: noteURL, kind: kind)
                foundation.updateSession(document: targetDoc) { $0.presentationMode = initialMode }
            }
            onChooseStudyNote(noteURL)
            return noteURL
        } catch {
            if !Task.isCancelled,
               LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot),
               !appLock.isLocked,
               !appLock.isNoteContentProtected(pdfURL) {
                onError(error.localizedDescription)
            }
            return nil
        }
    }

    @MainActor
    static func performCreatedStudyNoteInsertion(
        appLock: IPadAppLockController,
        sourcePDFURL: URL? = nil,
        isSameWorkspace: @escaping @MainActor () -> Bool,
        ensureStudyNote: @escaping @MainActor () async -> URL?,
        onInsert: @escaping @MainActor (URL) -> Void,
        onFallbackCopy: @escaping @MainActor () -> Void
    ) {
        let canProceedWithSource: @MainActor () -> Bool = {
            !appLock.isLocked && (sourcePDFURL.map { !appLock.isNoteContentProtected($0) } ?? true)
        }
        guard isSameWorkspace(), canProceedWithSource() else { return }
        Task { @MainActor in
            guard let noteURL = await ensureStudyNote(), isSameWorkspace(), canProceedWithSource() else {
                if isSameWorkspace(), canProceedWithSource() {
                    onFallbackCopy()
                }
                return
            }
            performWithUnlockedNote(
                at: noteURL,
                appLock: appLock,
                sourcePDFURL: sourcePDFURL,
                onDenied: {
                    guard isSameWorkspace(), canProceedWithSource() else { return }
                    onFallbackCopy()
                }
            ) {
                guard isSameWorkspace(), canProceedWithSource(), !appLock.isNoteContentProtected(noteURL) else {
                    if isSameWorkspace(), canProceedWithSource() {
                        onFallbackCopy()
                    }
                    return
                }
                onInsert(noteURL)
            }
        }
    }

    @MainActor
    static func performRegionExcerptCapture(
        image: UIImage,
        pageNumber: Int,
        pdfURL: URL,
        workspaceRoot: URL,
        studyNoteURL: URL?,
        appLock: IPadAppLockController,
        isSameWorkspace: @escaping @MainActor () -> Bool = { true },
        ensureStudyNote: @escaping () async -> URL?,
        onInserted: @escaping (String, URL) -> Void,
        onError: @escaping (String) -> Void
    ) {
        let canProceedWithPDF: @MainActor () -> Bool = {
            !appLock.isLocked && !appLock.isNoteContentProtected(pdfURL)
        }
        guard isSameWorkspace(), canProceedWithPDF() else { return }
        let lockedExisting = studyNoteURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        performWithUnlockedNote(at: lockedExisting, appLock: appLock, sourcePDFURL: pdfURL) {
            guard isSameWorkspace(), canProceedWithPDF() else { return }
            Task { @MainActor in
                guard let noteURL = await ensureStudyNote(), isSameWorkspace(), canProceedWithPDF() else { return }
                performWithUnlockedNote(at: noteURL, appLock: appLock, sourcePDFURL: pdfURL) {
                    guard isSameWorkspace(), canProceedWithPDF(), !appLock.isNoteContentProtected(noteURL) else { return }
                    Task { @MainActor in
                        do {
                            if let md = try await IPadPDFDocumentHelpers.saveRegionExcerptAsync(
                                image: image,
                                pdfURL: pdfURL,
                                page: pageNumber,
                                targetDirectory: noteURL.deletingLastPathComponent(),
                                root: workspaceRoot
                            ) {
                                guard isSameWorkspace(), canProceedWithPDF(), !appLock.isNoteContentProtected(noteURL) else { return }
                                onInserted(md, noteURL)
                            }
                        } catch {
                            if !Task.isCancelled, isSameWorkspace(), canProceedWithPDF(), !appLock.isNoteContentProtected(noteURL) {
                                onError(error.localizedDescription)
                            }
                        }
                    }
                }
            }
        }
    }
}
