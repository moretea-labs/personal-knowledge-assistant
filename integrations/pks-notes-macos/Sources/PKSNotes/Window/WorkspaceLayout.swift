import Foundation

/// Explicit algebraic state machine for Leafspan's main workspace canvas.
/// Enforces the max-2-pane design rule at the type level and eliminates
/// ad-hoc boolean priority chains across PDF, Note, and MindMap modes.
enum WorkspaceSurface: Equatable {
    case loading
    case welcome
    case transientImage(URL)
    case transientPDF(URL)
    case transientMarkdown
    case image(URL)
    case leafnote(URL)
    case pdfOnly(URL)
    case pdfStudy(pdf: URL, note: URL, showingMindMap: Bool)
    case dualMarkdown(primary: URL, secondary: URL)
    case dualPane(secondaryURL: URL?)
    case mindMap(showSource: Bool)
    case markdown(ReadingMode)
    case externalPreview

    var isDualPane: Bool {
        switch self {
        case .pdfStudy, .dualMarkdown, .dualPane, .mindMap(showSource: true), .markdown(.split):
            true
        default:
            false
        }
    }

    /// Only standalone MindMap may open a Markdown source split; embedded PDF Study
    /// MindMap is already the second pane and never nests a third column.
    var allowsMindMapSourceSplit: Bool {
        if case .mindMap = self { return true }
        return false
    }

    var minimumMainWidth: CGFloat {
        switch self {
        case .pdfStudy(_, _, let showingMindMap):
            NotesGeometry.studySplitThreshold(showingMindMap: showingMindMap)
        case .dualMarkdown, .dualPane:
            740
        default:
            NotesGeometry.standardMainMinimumWidth
        }
    }

    /// The inspector container must not flip between inline and sheet merely
    /// because one document changes its internal presentation (for example,
    /// PDF Study note -> Mind Map). Heavy surfaces own their own compact/split
    /// layout. Only a true two-document workspace requires a larger stable floor.
    var auxiliaryMinimumMainWidth: CGFloat {
        switch self {
        case .dualMarkdown, .dualPane:
            740
        default:
            NotesGeometry.standardMainMinimumWidth
        }
    }

    static func resolve(
        loadingNote: Bool,
        selected: URL?,
        secondaryNoteURL: URL? = nil,
        secondaryPaneActive: Bool = false,
        secondaryPaneURL: URL? = nil,
        isAnonymousDraft: Bool,
        hasActiveMarkdownDocument: Bool,
        externalBody: String?,
        transientExternalURL: URL?,
        previewImage: URL?,
        previewLeafnote: URL? = nil,
        previewPDF: URL?,
        showingMindMap: Bool,
        showingMindMapSourcePane: Bool,
        mindMapAllowed: Bool,
        mode: ReadingMode
    ) -> WorkspaceSurface {
        let isEmptyCanvas = hasNoActiveDocument(
            selected: selected,
            isAnonymousDraft: isAnonymousDraft,
            previewPDF: previewPDF,
            previewImage: previewImage,
            previewLeafnote: previewLeafnote,
            externalBody: externalBody
        )
        if loadingNote && isEmptyCanvas {
            return .loading
        }
        if isEmptyCanvas && transientExternalURL == nil {
            return .welcome
        }
        if let transient = transientExternalURL {
            return resolveTransientExternal(transient)
        }
        let resolvedSecondaryURL = secondaryPaneURL ?? secondaryNoteURL
        if secondaryPaneActive || secondaryPaneURL != nil {
            return resolveExplicitSecondaryPane(
                selected: selected,
                resolvedSecondaryURL: resolvedSecondaryURL,
                previewLeafnote: previewLeafnote,
                previewImage: previewImage,
                previewPDF: previewPDF,
                showingMindMap: showingMindMap,
                mindMapAllowed: mindMapAllowed,
                externalBody: externalBody
            )
        }
        if let previewSurface = resolvePrimaryPreview(
            selected: selected,
            previewLeafnote: previewLeafnote,
            previewImage: previewImage,
            previewPDF: previewPDF,
            showingMindMap: showingMindMap,
            mindMapAllowed: mindMapAllowed,
            externalBody: externalBody
        ) {
            return previewSurface
        }
        if showingMindMap && mindMapAllowed && hasActiveMarkdownDocument && externalBody == nil {
            return .mindMap(showSource: showingMindMapSourcePane)
        }
        if externalBody != nil {
            return .externalPreview
        }
        if let primary = selected, let secondary = secondaryNoteURL,
           primary.standardizedFileURL != secondary.standardizedFileURL {
            return .dualMarkdown(primary: primary, secondary: secondary)
        }
        return .markdown(mode)
    }

    private static func hasNoActiveDocument(
        selected: URL?,
        isAnonymousDraft: Bool,
        previewPDF: URL?,
        previewImage: URL?,
        previewLeafnote: URL?,
        externalBody: String?
    ) -> Bool {
        selected == nil
            && !isAnonymousDraft
            && previewPDF == nil
            && previewImage == nil
            && previewLeafnote == nil
            && externalBody == nil
    }

    private static func resolveTransientExternal(_ url: URL) -> WorkspaceSurface {
        if WorkspaceFiles.isSupportedImage(url) {
            return .transientImage(url)
        }
        if url.pathExtension.lowercased() == "pdf" {
            return .transientPDF(url)
        }
        return .transientMarkdown
    }

    private static func resolveExplicitSecondaryPane(
        selected: URL?,
        resolvedSecondaryURL: URL?,
        previewLeafnote: URL?,
        previewImage: URL?,
        previewPDF: URL?,
        showingMindMap: Bool,
        mindMapAllowed: Bool,
        externalBody: String?
    ) -> WorkspaceSurface {
        let isPlainPrimaryMarkdown = previewLeafnote == nil
            && previewImage == nil
            && previewPDF == nil
            && !(showingMindMap && mindMapAllowed)
            && externalBody == nil
        if isPlainPrimaryMarkdown,
           let primary = selected,
           let secondary = resolvedSecondaryURL,
           ["md", "markdown", "txt"].contains(secondary.pathExtension.lowercased()),
           primary.standardizedFileURL != secondary.standardizedFileURL {
            return .dualMarkdown(primary: primary, secondary: secondary)
        }
        return .dualPane(secondaryURL: resolvedSecondaryURL)
    }

    private static func resolvePrimaryPreview(
        selected: URL?,
        previewLeafnote: URL?,
        previewImage: URL?,
        previewPDF: URL?,
        showingMindMap: Bool,
        mindMapAllowed: Bool,
        externalBody: String?
    ) -> WorkspaceSurface? {
        if let leafnote = previewLeafnote {
            return .leafnote(leafnote)
        }
        if let image = previewImage {
            return .image(image)
        }
        if let pdf = previewPDF {
            if let note = selected, externalBody == nil {
                return .pdfStudy(
                    pdf: pdf,
                    note: note,
                    showingMindMap: showingMindMap && mindMapAllowed
                )
            }
            return .pdfOnly(pdf)
        }
        return nil
    }
}
