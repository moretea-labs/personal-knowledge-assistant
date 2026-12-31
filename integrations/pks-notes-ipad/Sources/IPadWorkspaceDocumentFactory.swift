import Foundation
import LeafspanShared

enum IPadWorkspaceFactoryError: LocalizedError {
    case unsupportedDocumentType

    var errorDescription: String? {
        switch self {
        case .unsupportedDocumentType:
            return String(localized: "This file type cannot be opened in Leafspan.")
        }
    }
}

@MainActor
enum IPadWorkspaceDocumentFactory {
    static func createFolder(name: String, in directory: URL) throws -> LeafspanDocument {
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            name,
            fallback: String(localized: "Untitled Folder")
        )
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: directory,
            baseName: safeBase,
            pathExtension: nil
        )
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
        try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
            at: candidate,
            withIntermediateDirectories: true
        )
        return LeafspanDocument(url: candidate, kind: .folder, modifiedAt: Date())
    }

    static func createNote(
        title: String,
        in directory: URL,
        initialContent: String?
    ) throws -> LeafspanDocument {
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            title,
            fallback: String(localized: "Untitled Note")
        )
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: directory,
            baseName: safeBase,
            pathExtension: "md"
        )
        let content = initialContent ?? "# \(safeBase)\n\n"
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: candidate)
        return LeafspanDocument(url: candidate, kind: .markdown, modifiedAt: Date())
    }

    static func quickCapture(
        trimmedBody: String,
        title: String,
        tags: [String],
        in directory: URL,
        workspaceRoot: URL?,
        source: String?
    ) throws -> (document: LeafspanDocument, isShortNote: Bool) {
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: directory)
        let result = try IPadShortNoteService.createQuickCaptureDocument(
            body: trimmedBody,
            title: title,
            tags: tags,
            targetDirectory: directory,
            workspaceRoot: workspaceRoot,
            source: source
        )
        let created = LeafspanDocument(url: result.url, kind: .markdown, modifiedAt: Date())
        return (created, result.isShortNote)
    }

    static func createMindMap(title: String, in directory: URL) throws -> LeafspanDocument {
        let fallback = String(localized: "Untitled Mind Map")
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(title, fallback: fallback)
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: directory,
            baseName: safeBase,
            pathExtension: "md"
        )
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = (trimmed.isEmpty || trimmed == "." || trimmed == "..") ? safeBase : trimmed
        let content = "# \(displayTitle)\n\n- \(String(localized: "Topic 1"))\n- \(String(localized: "Topic 2"))\n"
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(content.utf8), to: candidate)
        return LeafspanDocument(url: candidate, kind: .markdown, modifiedAt: Date())
    }

    static func importDocument(
        from sourceURL: URL,
        into directory: URL,
        workspaceRoot: URL?
    ) throws -> LeafspanDocument {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let kind = LeafspanDocumentKind(url: sourceURL)
        guard kind.opensInsideLeafspan else {
            throw IPadWorkspaceFactoryError.unsupportedDocumentType
        }

        let destination = LeafspanSafeFileCopier.importDestinationURL(
            for: sourceURL,
            in: directory,
            fallbackTitle: String(localized: "Untitled Note")
        )
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: destination)
        try LeafspanSafeFileCopier.copyItemSafely(from: sourceURL, to: destination, workspaceRoot: workspaceRoot)
        return LeafspanDocument(url: destination, kind: kind, modifiedAt: Date())
    }

    @MainActor
    @discardableResult
    static func performDuplicateDocument(
        _ document: LeafspanDocument,
        workspace: IPadWorkspaceCoordinator,
        appLock: IPadAppLockController? = nil
    ) async -> LeafspanDocument? {
        guard document.kind != .folder else { return nil }
        let expectedRoot = workspace.root?.standardizedFileURL
        await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: document)
        guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return nil }
        let sourceURL = document.url
        let destination = LeafspanWorkspacePathUtilities.uniqueDuplicateURL(
            for: sourceURL,
            copySuffix: "Copy"
        )
        do {
            IPadWorkspaceSaveLifecycle.clearDeletionFences(at: destination)
            try await Task.detached(priority: .userInitiated) {
                try LeafspanSafeFileCopier.copyItemSafely(
                    from: sourceURL,
                    to: destination,
                    workspaceRoot: expectedRoot
                )
            }.value
            appLock?.inheritLockIfSourceLocked(sourceURL: sourceURL, destinationURL: destination)
            guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return nil }
            workspace.registerCreatedDocument(at: destination, kind: document.kind, selectImmediately: false)
            return workspace.document(at: destination)
                ?? LeafspanDocument(url: destination, kind: document.kind, modifiedAt: Date())
        } catch {
            if LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) {
                workspace.errorMessage = error.localizedDescription
            }
            return nil
        }
    }

    static func createHandwrittenNote(
        title: String,
        canvasMode: LeafspanInkCanvasMode,
        paperPreset: LeafspanInkPaperPreset,
        orientation: LeafspanInkPageOrientation,
        starterTemplate: LeafspanHandwrittenStarterTemplate,
        in directory: URL
    ) async throws -> LeafspanDocument {
        let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            title,
            fallback: String(localized: "Handwritten Note")
        )
        let candidate = LeafspanWorkspacePathUtilities.uniqueDestinationURL(
            directory: directory,
            baseName: safeBase,
            pathExtension: "leafnote"
        )
        let effectivePreset: LeafspanInkPaperPreset = canvasMode == .infinite ? .infinite : paperPreset
        let canvasSize = effectivePreset.canvasSize(orientation: orientation)
        let pageID = LeafspanInkPageID(rawValue: "page-1")
        let starter = LeafspanHandwrittenStarterTemplate.starterDiagram(
            for: starterTemplate,
            pageID: pageID,
            canvasSize: canvasSize,
            labels: LeafspanHandwrittenStarterTemplate.localizedLabels
        )
        let initialLayer = LeafspanInkLayerDescriptor(
            id: LeafspanInkLayerID(rawValue: "layer-page-1"),
            pageID: pageID
        )
        let descriptor = LeafspanInkDocumentDescriptor(
            canvasMode: canvasMode,
            paperPreset: effectivePreset,
            orientation: orientation,
            pages: [
                LeafspanInkPageDescriptor(
                    id: pageID,
                    coordinateSpace: LeafspanInkCoordinateSpace(canvasSize: canvasSize)
                )
            ],
            layers: [initialLayer],
            nodes: starter.nodes,
            connectors: starter.connectors
        )
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: candidate)
        let packageStore = LeafspanInkPackageStore(rootURL: candidate)
        try await packageStore.createDocument(descriptor)
        return LeafspanDocument(url: candidate, kind: .handwritten, modifiedAt: Date())
    }

    static func createNoteFromTemplate(
        _ template: LeafspanNoteTemplate,
        in directory: URL,
        workspaceRoot: URL,
        title: String?
    ) throws -> LeafspanDocument {
        let resolvedTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : template.name
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: directory)
        let createdURL = try LeafspanTemplateKit.createNote(
            from: template,
            in: directory,
            workspaceRoot: workspaceRoot,
            title: resolvedTitle
        )
        return LeafspanDocument(url: createdURL, kind: .markdown, modifiedAt: Date())
    }

    static func createStarterGuide(
        in directory: URL,
        language: LeafspanStudyLanguage = IPadPDFDocumentHelpers.resolvedDigestLanguage()
    ) async throws -> (folder: LeafspanDocument, welcome: LeafspanDocument) {
        let guideLanguage = LeafspanStarterGuideKit.Language(studyLanguage: language)
        IPadWorkspaceSaveLifecycle.clearDeletionFences(at: directory)
        let result = try await LeafspanStarterGuideKit.createStarterGuide(
            in: directory,
            language: guideLanguage
        )
        let welcomeDoc = LeafspanDocument(url: result.welcomeNoteURL, kind: .markdown, modifiedAt: Date())
        let folderDoc = LeafspanDocument(
            url: result.folderURL,
            kind: .folder,
            children: [welcomeDoc],
            modifiedAt: Date()
        )
        return (folderDoc, welcomeDoc)
    }

    static func resolveLeafnoteDocument(
        target: String,
        relativeTo baseURL: URL?,
        workspaceRoot: URL?,
        handwrittenDocuments: [LeafspanDocument],
        lookupDocument: (URL) -> LeafspanDocument?
    ) -> LeafspanDocument? {
        let (pathPart, _) = LeafspanMarkdownAttachmentDestination.splitPathAndFragment(target)
        guard !pathPart.isEmpty else { return nil }
        let decoded = pathPart.removingPercentEncoding ?? pathPart
        let normalizedName = decoded.lowercased().hasSuffix(".leafnote") ? decoded : decoded + ".leafnote"

        if let baseDir = baseURL?.deletingLastPathComponent() {
            let direct = baseDir.appendingPathComponent(normalizedName).standardizedFileURL
            if let found = lookupDocument(direct) {
                return found
            }
            if let workspaceRoot {
                if case .success(let validated) = LeafspanPathSecurity.validateContainedURL(direct, in: workspaceRoot, allowSymlinks: false),
                   FileManager.default.fileExists(atPath: validated.path) {
                    return LeafspanDocument(url: validated, kind: .handwritten)
                }
            } else if FileManager.default.fileExists(atPath: direct.path) {
                return LeafspanDocument(url: direct, kind: .handwritten)
            }
        }

        if let workspaceRoot {
            let fromRoot = workspaceRoot.appendingPathComponent(normalizedName).standardizedFileURL
            if let found = lookupDocument(fromRoot) {
                return found
            }
        }

        let targetLower = URL(fileURLWithPath: normalizedName).deletingPathExtension().lastPathComponent.lowercased()
        let normalizedLower = normalizedName.lowercased()
        return handwrittenDocuments.first { doc in
            doc.name.lowercased() == targetLower || doc.url.lastPathComponent.lowercased() == normalizedLower
        }
    }
}

extension LeafspanHandwrittenStarterTemplate {
    var localizedTitle: String {
        switch self {
        case .blank: String(localized: "Blank")
        case .flowchart: String(localized: "Flowchart")
        case .architecture: String(localized: "Architecture")
        case .cornell: String(localized: "Cornell Notes")
        }
    }

    static var localizedLabels: LeafspanHandwrittenStarterTemplate.Labels {
        Labels(
            start: String(localized: "Start"),
            process: String(localized: "Process"),
            decision: String(localized: "Decision"),
            done: String(localized: "Done"),
            retry: String(localized: "Retry"),
            yes: String(localized: "Yes"),
            no: String(localized: "No"),
            cuesAndQuestions: String(localized: "Cues & Questions"),
            notes: String(localized: "Notes"),
            summary: String(localized: "Summary")
        )
    }
}
