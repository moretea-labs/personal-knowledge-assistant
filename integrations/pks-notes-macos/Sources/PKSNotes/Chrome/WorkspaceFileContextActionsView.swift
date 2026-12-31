import LeafspanShared
import SwiftUI

/// Pure eligibility and presentation helpers for file, folder, and search-result
/// context menus, keeping `NotesWindow` free of filesystem and path checks.
enum WorkspaceFileActionsPolicy {
    /// Lexical + canonical-root containment check used when a caller has not
    /// already verified workspace ownership. Every mutating action revalidates
    /// with `NotesModel.canManage` before touching disk.
    static func canPresentManageActions(for item: URL, root: URL?) -> Bool {
        guard let root else { return false }
        let canonicalRoot = root.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let canonicalItem = item.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = canonicalRoot.path
        let itemPath = canonicalItem.path
        guard itemPath != rootPath else { return false }
        let prefix = rootPath == "/" ? "/" : (rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
        return itemPath.hasPrefix(prefix)
    }

    static func isFolder(_ url: URL, knownIsFolder: Bool?) -> Bool {
        if let knownIsFolder { return knownIsFolder }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            && !WorkspaceFiles.isOpaqueDocumentPackage(url)
    }

    static func isImportableMindMap(_ url: URL) -> Bool {
        ["mindnode", "xmind"].contains(url.pathExtension.lowercased())
    }

    static func isSelectedDirtyDocument(selected: URL?, target: URL, isDirty: Bool) -> Bool {
        guard isDirty, let selected else { return false }
        return LeafspanWorkspacePathUtilities.isSamePath(selected, target, resolveSymlinks: true)
    }
}

/// Action callbacks bridged from `NotesWindow` into `WorkspaceFileContextActionsView`
/// and `WorkspaceSearchResultContextActionsView`.
struct WorkspaceFileActionHandlers {
    let beginNewNote: (URL) -> Void
    let beginNewFolder: (URL) -> Void
    let importAsEditableMindMap: (URL) -> Void
    let openTwoFilesSideBySide: (URL, URL) -> Void
    let openInSplitPane: (URL) -> Void
    let openInPrimaryPane: (URL) -> Void
    let beginRename: (URL) -> Void
    let chooseDestination: (URL, Bool) -> Void
    let requestMoveToTrash: (URL) -> Void
}

/// Context menu and toolbar action menu for a workspace file or folder.
struct WorkspaceFileContextActionsView: View {
    let url: URL
    let includesOpenInLeafspanAction: Bool
    let knownIsFolder: Bool?
    let knownCanManage: Bool?
    let knownIsCloudOnly: Bool
    let model: NotesModel
    let language: AppLanguage
    let multiSelectedSidebarURLs: [URL]
    let hasSecondaryPane: Bool
    let handlers: WorkspaceFileActionHandlers

    init(
        url: URL,
        includesOpenInLeafspanAction: Bool = true,
        knownIsFolder: Bool? = nil,
        knownCanManage: Bool? = nil,
        knownIsCloudOnly: Bool = false,
        model: NotesModel,
        language: AppLanguage,
        multiSelectedSidebarURLs: [URL],
        hasSecondaryPane: Bool,
        handlers: WorkspaceFileActionHandlers
    ) {
        self.url = url
        self.includesOpenInLeafspanAction = includesOpenInLeafspanAction
        self.knownIsFolder = knownIsFolder
        self.knownCanManage = knownCanManage
        self.knownIsCloudOnly = knownIsCloudOnly
        self.model = model
        self.language = language
        self.multiSelectedSidebarURLs = multiSelectedSidebarURLs
        self.hasSecondaryPane = hasSecondaryPane
        self.handlers = handlers
    }

    var body: some View {
        let isFolder = WorkspaceFileActionsPolicy.isFolder(url, knownIsFolder: knownIsFolder)
        let canManage = knownCanManage
            ?? WorkspaceFileActionsPolicy.canPresentManageActions(for: url, root: model.root)

        if isFolder {
            WorkspaceFolderContextActionsView(
                url: url,
                canManage: canManage,
                model: model,
                language: language,
                handlers: handlers
            )
        } else {
            WorkspaceDocumentContextActionsView(
                url: url,
                includesOpenInLeafspanAction: includesOpenInLeafspanAction,
                canManage: canManage,
                knownIsCloudOnly: knownIsCloudOnly,
                model: model,
                language: language,
                multiSelectedSidebarURLs: multiSelectedSidebarURLs,
                hasSecondaryPane: hasSecondaryPane,
                handlers: handlers
            )
        }
    }
}

private struct WorkspaceFolderContextActionsView: View {
    let url: URL
    let canManage: Bool
    let model: NotesModel
    let language: AppLanguage
    let handlers: WorkspaceFileActionHandlers

    var body: some View {
        Button(language.text("New Note Here"), systemImage: "square.and.pencil") {
            handlers.beginNewNote(url)
        }
        Button(language.text("New Folder…"), systemImage: "folder.badge.plus") {
            handlers.beginNewFolder(url)
        }
        Divider()
        WorkspaceCloudFolderDownloadMenuItem(url: url, model: model, language: language)
        Button(language.text("Show in Finder"), systemImage: "folder") {
            model.revealInFinder(url)
        }
        if canManage {
            WorkspaceManageFileActionsView(
                url: url,
                model: model,
                language: language,
                handlers: handlers
            )
        }
    }
}

private struct WorkspaceDocumentContextActionsView: View {
    let url: URL
    let includesOpenInLeafspanAction: Bool
    let canManage: Bool
    let knownIsCloudOnly: Bool
    let model: NotesModel
    let language: AppLanguage
    let multiSelectedSidebarURLs: [URL]
    let hasSecondaryPane: Bool
    let handlers: WorkspaceFileActionHandlers

    var body: some View {
        if WorkspaceFileActionsPolicy.isImportableMindMap(url) {
            Button(
                language.text("Import as Editable Mind Map"),
                systemImage: "point.3.connected.trianglepath.dotted"
            ) {
                handlers.importAsEditableMindMap(url)
            }
            Divider()
        }
        WorkspaceDocumentOpenActionsView(
            url: url,
            includesOpenInLeafspanAction: includesOpenInLeafspanAction,
            model: model,
            language: language,
            multiSelectedSidebarURLs: multiSelectedSidebarURLs,
            hasSecondaryPane: hasSecondaryPane,
            handlers: handlers
        )
        WorkspaceCloudFileDownloadMenuItem(
            url: url,
            isCloudOnly: knownIsCloudOnly,
            model: model,
            language: language
        )
        Button(language.text("Quick Look"), systemImage: "eye") {
            SidebarQuickLookPresenter.shared.preview(url: url)
        }
        Button(language.text("Show in Finder"), systemImage: "folder") {
            model.revealInFinder(url)
        }
        Button(language.text("Copy Absolute Path"), systemImage: "doc.on.doc") {
            model.copySource(WorkspacePathPresentation.canonicalAbsolutePath(for: url))
        }
        ShareLink(item: url) {
            Label(language.text("Share…"), systemImage: "square.and.arrow.up")
        }
        if WorkspaceFileActionsPolicy.isSelectedDirtyDocument(
            selected: model.selected,
            target: url,
            isDirty: model.isDirty
        ) {
            Button(language.text("Save Draft Copy"), systemImage: "doc.badge.plus") {
                model.saveDraftCopy()
            }
            .accessibilityIdentifier("pks-save-draft-copy")
        }
        MarkdownFileContextActionsView(url: url, model: model, language: language)
        if canManage {
            WorkspaceManageFileActionsView(
                url: url,
                model: model,
                language: language,
                handlers: handlers
            )
        }
    }
}

private struct WorkspaceDocumentOpenActionsView: View {
    let url: URL
    let includesOpenInLeafspanAction: Bool
    let model: NotesModel
    let language: AppLanguage
    let multiSelectedSidebarURLs: [URL]
    let hasSecondaryPane: Bool
    let handlers: WorkspaceFileActionHandlers

    var body: some View {
        if WorkspaceFiles.opensInsideLeafspan(url) {
            if includesOpenInLeafspanAction {
                Button(language.text("Open in Leafspan"), systemImage: "doc.text.magnifyingglass") {
                    model.openTransientFile(url)
                }
            }
            if multiSelectedSidebarURLs.count >= 2 {
                Button(language.text("Open Selected 2 Files Side by Side"), systemImage: "rectangle.split.2x1") {
                    handlers.openTwoFilesSideBySide(
                        multiSelectedSidebarURLs[0],
                        multiSelectedSidebarURLs[1]
                    )
                }
                Divider()
            }
            Button(language.text("Open in Right Pane"), systemImage: "rectangle.split.2x1") {
                handlers.openInSplitPane(url)
            }
            if hasSecondaryPane {
                Button(language.text("Open in Left Pane"), systemImage: "sidebar.left") {
                    handlers.openInPrimaryPane(url)
                }
            }
        } else {
            Button(language.text("Open with Default App"), systemImage: "arrow.up.right.square") {
                model.openInDefaultApp(url)
            }
        }
    }
}

private struct WorkspaceManageFileActionsView: View {
    let url: URL
    let model: NotesModel
    let language: AppLanguage
    let handlers: WorkspaceFileActionHandlers

    var body: some View {
        Divider()
        Button(language.text("Rename…"), systemImage: "pencil") {
            handlers.beginRename(url)
        }
        .disabled(model.fileOperationInProgress != nil)
        Button(language.text("Move to Folder…"), systemImage: "folder.badge.gearshape") {
            handlers.chooseDestination(url, false)
        }
        .disabled(model.fileOperationInProgress != nil)
        Button(language.text("Copy to Folder…"), systemImage: "doc.on.doc") {
            handlers.chooseDestination(url, true)
        }
        .disabled(model.fileOperationInProgress != nil)
        Button(role: .destructive) {
            handlers.requestMoveToTrash(url)
        } label: {
            Label(language.text("Move to Trash"), systemImage: "trash")
        }
        .disabled(model.fileOperationInProgress != nil)
    }
}

/// Context menu for a knowledge search result (local file, web source, or raw URI).
struct WorkspaceSearchResultContextActionsView: View {
    let hit: SearchHit
    let model: NotesModel
    let language: AppLanguage
    let multiSelectedSidebarURLs: [URL]
    let hasSecondaryPane: Bool
    let handlers: WorkspaceFileActionHandlers

    var body: some View {
        if let file = hit.localFileURL {
            // SearchHit is a document/chunk result. Local sources resolve to files,
            // never directory navigation rows, so avoid synchronous metadata I/O.
            WorkspaceFileContextActionsView(
                url: file,
                knownIsFolder: false,
                model: model,
                language: language,
                multiSelectedSidebarURLs: multiSelectedSidebarURLs,
                hasSecondaryPane: hasSecondaryPane,
                handlers: handlers
            )
        } else if let link = hit.webURL {
            Button(language.text("Open Source in Browser"), systemImage: "globe") {
                model.openSourceLink(link)
            }
            Button(language.text("Copy Source Link"), systemImage: "link") {
                model.copySource(link.absoluteString)
            }
        } else {
            Button(language.text("Copy Source Identifier"), systemImage: "doc.on.doc") {
                model.copySource(hit.uri)
            }
        }
    }
}
