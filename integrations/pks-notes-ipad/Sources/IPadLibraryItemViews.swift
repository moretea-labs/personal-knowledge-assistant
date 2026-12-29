import LeafspanShared
import SwiftUI

struct IPadLibraryDocumentContextMenu: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appLock: IPadAppLockController

    let item: LeafspanDocument
    let isSearchActive: Bool
    let onStartSelection: (LeafspanDocument) -> Void
    let onRenameDocument: (LeafspanDocument) -> Void
    let onDeleteDocument: (LeafspanDocument) -> Void
    var onEditTags: ((LeafspanDocument) -> Void)? = nil

    var body: some View {
        if !isSearchActive {
            Button {
                onStartSelection(item)
            } label: {
                Label(String(localized: "Select Items"), systemImage: "checkmark.circle")
            }
            Divider()
        }
        if item.kind.opensInsideLeafspan {
            Button {
                openWindow(id: "document-window", value: item.url)
            } label: {
                Label(String(localized: "Open in New Window"), systemImage: "rectangle.badge.plus")
            }
            Button { workspace.toggleFavorite(item) } label: {
                Label(workspace.isFavorite(item) ? String(localized: "Remove Favorite") : String(localized: "Add to Favorites"),
                      systemImage: workspace.isFavorite(item) ? "star.slash" : "star")
            }
            if !LeafspanCloudConflictDetector.isConflictCopyFilename(item.url.lastPathComponent) {
                Button {
                    Task {
                        await appLock.toggleNoteLock(for: item.url, title: item.name)
                    }
                } label: {
                    let locked = appLock.isNoteLocked(item.url)
                    Label(
                        locked ? String(localized: "Remove Lock") : String(localized: "Lock Note"),
                        systemImage: locked ? "lock.open" : "lock"
                    )
                }
            }
            Divider()
            if item.kind == .markdown, let onEditTags {
                Button {
                    appLock.performAfterUnlock(for: item) { onEditTags(item) }
                } label: {
                    Label(String(localized: "Manage Tags…"), systemImage: "tag")
                }
            }
            Button { onRenameDocument(item) } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
            Button {
                appLock.performAfterUnlock(for: item) {
                    if let duplicated = workspace.duplicateDocument(item) {
                        appLock.inheritLockIfSourceLocked(sourceURL: item.url, destinationURL: duplicated.url)
                    }
                }
            } label: { Label(String(localized: "Duplicate"), systemImage: "doc.on.doc") }
            if let rootURL = workspace.root {
                let rootPath = rootURL.standardized.path
                let currentParentPath = (item.id as NSString).deletingLastPathComponent
                let folders = workspace.allFolders.filter {
                    $0.id != currentParentPath
                }
                if rootPath != currentParentPath || !folders.isEmpty {
                    Menu {
                        if rootPath != currentParentPath {
                            Button {
                                moveItem(item, to: rootURL)
                            } label: {
                                Label(String(localized: "Workspace Root"), systemImage: "house")
                            }
                        }
                        ForEach(folders) { folder in
                            Button {
                                moveItem(item, to: folder.url)
                            } label: {
                                Label(folder.name, systemImage: "folder")
                            }
                        }
                    } label: {
                        Label(String(localized: "Move to Folder"), systemImage: "folder")
                    }
                }
            }
            if LeafspanCloudFileInspector.isCloudBackedURL(item.url)
                || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: item.url) {
                Button {
                    IPadCloudDownloadActions.triggerDownload(for: item.url)
                } label: {
                    Label(String(localized: "Download Locally"), systemImage: "icloud.and.arrow.down")
                }
            }
            Button {
                appLock.performAfterUnlock(for: item) { platform.share(url: item.url) }
            } label: { Label(String(localized: "Share"), systemImage: "square.and.arrow.up") }
            Divider()
            Button(role: .destructive) { onDeleteDocument(item) } label: { Label(String(localized: "Delete"), systemImage: "trash") }
        } else if item.kind == .folder {
            if LeafspanCloudFileInspector.isCloudBackedURL(item.url) {
                Button {
                    IPadCloudDownloadActions.triggerDownload(for: item.url)
                } label: {
                    Label(String(localized: "Download Folder Locally"), systemImage: "icloud.and.arrow.down")
                }
                Divider()
            }
            Button { onRenameDocument(item) } label: { Label(String(localized: "Rename"), systemImage: "pencil") }
            if let rootURL = workspace.root {
                let rootPath = rootURL.standardized.path
                let currentParentPath = (item.id as NSString).deletingLastPathComponent
                let itemPath = item.id
                let itemPrefix = itemPath.hasSuffix("/") ? itemPath : itemPath + "/"
                let folders = workspace.allFolders.filter {
                    let fPath = $0.id
                    return fPath != currentParentPath
                        && fPath != itemPath
                        && !fPath.hasPrefix(itemPrefix)
                }
                if rootPath != currentParentPath || !folders.isEmpty {
                    Menu {
                        if rootPath != currentParentPath {
                            Button {
                                moveItem(item, to: rootURL)
                            } label: {
                                Label(String(localized: "Workspace Root"), systemImage: "house")
                            }
                        }
                        ForEach(folders) { folder in
                            Button {
                                moveItem(item, to: folder.url)
                            } label: {
                                Label(folder.name, systemImage: "folder")
                            }
                        }
                    } label: {
                        Label(String(localized: "Move to Folder"), systemImage: "folder")
                    }
                }
            }
            Divider()
            Button(role: .destructive) { onDeleteDocument(item) } label: { Label(String(localized: "Delete"), systemImage: "trash") }
        }
    }

    private func moveItem(_ item: LeafspanDocument, to folderURL: URL) {
        appLock.performAfterUnlock(
            forDocuments: [item],
            batchReason: String(localized: "Unlock Leafspan to view your notes.")
        ) {
            _ = workspace.moveDocument(item, toFolder: folderURL)
        }
    }
}

struct IPadLibraryShelfCard<MenuContent: View>: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    let item: LeafspanDocument
    let isSelecting: Bool
    let isSelected: Bool
    let onTap: () -> Void
    @ViewBuilder let contextMenuContent: () -> MenuContent

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                IPadShelfCardCover(
                    item: item,
                    isFavorite: item.kind.opensInsideLeafspan && workspace.isFavorite(item),
                    isLocked: item.kind.opensInsideLeafspan && appLock.isNoteLocked(item.url),
                    badgeLabel: IPadLibraryFormatters.kindBadgeLabel(for: item.kind)
                )
                .overlay(alignment: .topLeading) {
                    IPadCloudStatusBadge(url: item.url, showsPillBackground: true)
                        .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                            .background(Circle().fill(appearance.theme.canvas.opacity(0.92)).padding(2))
                            .padding(8)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(appearance.theme.accent, lineWidth: isSelected ? 2.2 : 0)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(IPadLibraryFormatters.subtitle(for: item, modificationDates: workspace.modificationDates))
                        .font(.caption2)
                        .foregroundStyle(appearance.theme.mutedInk)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(IPadShelfCardButtonStyle())
        .hoverEffect(.lift)
        .accessibilityIdentifier("leafspan.library.card.\(item.url.lastPathComponent)")
        .draggable(item.url)
        .contextMenu { contextMenuContent() }
    }
}

struct IPadLibraryCompactFolderCard<MenuContent: View>: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let item: LeafspanDocument
    let isSelecting: Bool
    let isSelected: Bool
    let onTap: () -> Void
    var onDropURLs: (([URL]) -> Bool)? = nil
    @ViewBuilder let contextMenuContent: () -> MenuContent

    @State private var isDropTargeted = false

    var body: some View {
        let tint = item.kind.iPadTint(theme: appearance.theme)
        let isHighlighted = isSelected || isDropTargeted
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint.opacity(0.9))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.11)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                    Text(IPadLibraryFormatters.subtitle(for: item, modificationDates: workspace.modificationDates))
                        .font(.caption2)
                        .foregroundStyle(appearance.theme.mutedInk)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isHighlighted ? appearance.theme.selectionFill : appearance.theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? appearance.theme.accent : appearance.theme.hairline,
                        lineWidth: isDropTargeted ? 2.0 : (isSelected ? 1.5 : 0.75)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(IPadShelfCardButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityIdentifier("leafspan.library.card.\(item.url.lastPathComponent)")
        .draggable(item.url)
        .dropDestination(for: URL.self) { urls, _ in
            guard let onDropURLs else { return false }
            return onDropURLs(urls)
        } isTargeted: { targeted in
            guard onDropURLs != nil else {
                isDropTargeted = false
                return
            }
            withAnimation(.easeInOut(duration: 0.14)) {
                isDropTargeted = targeted
            }
        }
        .contextMenu { contextMenuContent() }
    }
}

struct IPadLibraryShelfListRow<MenuContent: View>: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    let item: LeafspanDocument
    let isSelecting: Bool
    let isSelected: Bool
    let onTap: () -> Void
    var onDropURLs: (([URL]) -> Bool)? = nil
    @ViewBuilder let contextMenuContent: () -> MenuContent

    @State private var isDropTargeted = false

    var body: some View {
        let tint = item.kind.iPadTint(theme: appearance.theme)
        let isFav = item.kind.opensInsideLeafspan && workspace.isFavorite(item)
        let isHighlighted = isSelected || isDropTargeted
        return HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                    }
                    Image(systemName: item.kind.iPadSymbolName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.11)))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(appearance.theme.ink).lineLimit(1)
                            if item.kind.opensInsideLeafspan && appLock.isNoteLocked(item.url) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .accessibilityLabel(String(localized: "Locked"))
                            }
                        }
                        Text(IPadLibraryFormatters.subtitle(for: item, modificationDates: workspace.modificationDates)).font(.caption).foregroundStyle(appearance.theme.mutedInk).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.library.row.\(item.url.lastPathComponent)")

            if item.kind.opensInsideLeafspan {
                IPadCloudStatusBadge(url: item.url)
            }

            if item.kind.opensInsideLeafspan {
                Button {
                    workspace.toggleFavorite(item)
                } label: {
                    Image(systemName: isFav ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isFav ? appearance.theme.accent : appearance.theme.mutedInk.opacity(0.55))
                        .frame(
                            minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFav ? String(localized: "Remove Favorite") : String(localized: "Add to Favorites"))
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk.opacity(0.7))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isHighlighted ? appearance.theme.selectionFill : appearance.theme.surface.opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isHighlighted ? appearance.theme.accent.opacity(isDropTargeted ? 0.9 : 0.55) : appearance.theme.hairline.opacity(0.6), lineWidth: isDropTargeted ? 1.8 : (isSelected ? 1.2 : 0.5)))
        .hoverEffect(.highlight)
        .draggable(item.url)
        .dropDestination(for: URL.self) { urls, _ in
            guard item.kind == .folder, let onDropURLs else { return false }
            return onDropURLs(urls)
        } isTargeted: { targeted in
            guard item.kind == .folder, onDropURLs != nil else {
                isDropTargeted = false
                return
            }
            withAnimation(.easeInOut(duration: 0.14)) {
                isDropTargeted = targeted
            }
        }
        .contextMenu { contextMenuContent() }
    }
}

struct IPadLibrarySearchResultsShelf: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    @Binding var searchVisibleLimit: Int
    let onOpenDocument: (LeafspanDocument) -> Void

    var body: some View {
        if workspace.isSearching && workspace.searchResult.hits.isEmpty {
            VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity)
        } else if workspace.searchResult.hits.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "magnifyingglass").font(.system(size: 28, weight: .light)).foregroundStyle(appearance.theme.mutedInk)
                Text(String(localized: "No Results")).font(.headline).foregroundStyle(appearance.theme.ink)
                Text(String(localized: "No matching notes found.")).font(.subheadline).foregroundStyle(appearance.theme.secondaryInk)
                Spacer()
            }.frame(maxWidth: .infinity)
        } else {
            let allHits = workspace.searchResult.hits
            let visibleHits = allHits.prefix(searchVisibleLimit)
            let prefetchIdx = max(0, visibleHits.count - 4)
            let hasMoreHits = searchVisibleLimit < allHits.count
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(Array(visibleHits.enumerated()), id: \.element.id) { idx, hit in
                        let resolvedDoc = workspace.document(withID: hit.uri)
                            ?? hit.localFileURL.flatMap { workspace.document(at: $0) }
                        Button {
                            if let doc = resolvedDoc {
                                if let matchedPage = LeafspanPDFSearchNavigator.matchedPage(
                                    for: hit,
                                    isPDF: doc.kind == .pdf,
                                    isHandwritten: doc.kind == .handwritten
                                ) {
                                    foundation.updateSession(document: doc) { session in
                                        session.viewport.page = matchedPage
                                    }
                                }
                                onOpenDocument(doc)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(hit.title).font(.subheadline.weight(.semibold)).foregroundStyle(appearance.theme.ink).lineLimit(1)
                                    if let doc = resolvedDoc, appLock.isNoteLocked(doc.url) {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(appearance.theme.accent)
                                            .accessibilityLabel(String(localized: "Locked"))
                                    }
                                }
                                if !hit.sourceLocation.isEmpty {
                                    Text(hit.sourceLocation).font(.caption2).foregroundStyle(appearance.theme.mutedInk).lineLimit(1)
                                }
                                let isProtected = resolvedDoc.map { appLock.isNoteContentProtected($0.url) } ?? false
                                if !isProtected, let snippet = hit.snippet, !snippet.isEmpty {
                                    Text(snippet).font(.caption).foregroundStyle(appearance.theme.secondaryInk).lineLimit(2)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(appearance.theme.surface))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if idx >= prefetchIdx && searchVisibleLimit < allHits.count {
                                searchVisibleLimit = min(allHits.count, searchVisibleLimit + 20)
                            }
                        }
                    }

                    if hasMoreHits {
                        HStack(spacing: 12) {
                            Text(
                                String(
                                    format: String(localized: "Showing %lld of %lld"),
                                    Int64(visibleHits.count),
                                    Int64(allHits.count)
                                )
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(appearance.theme.mutedInk)

                            Button {
                                searchVisibleLimit = min(allHits.count, searchVisibleLimit + 20)
                            } label: {
                                Text(String(localized: "Load More"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                                    .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 12)
                        .onAppear {
                            searchVisibleLimit = min(allHits.count, searchVisibleLimit + 20)
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 16)
            }
        }
    }
}

struct IPadLibraryEmptyShelfView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let currentFolder: LeafspanDocument?
    let selectedSection: IPadLibrarySection
    let onSelectAll: () -> Void
    let onCreateNote: (URL?) -> Void
    let onCreateHandwritten: (URL?) -> Void
    let onCreateMindMap: (URL?) -> Void
    let onCreateStarterGuide: (URL?) -> Void
    let onImportFile: (URL?) -> Void

    private var emptyShelfTitle: String {
        if currentFolder != nil {
            return String(localized: "This folder is empty.")
        }
        switch selectedSection {
        case .all, .notes: return String(localized: "This folder is empty.")
        case .shortNotes: return String(localized: "No Short Notes Yet")
        case .recent: return String(localized: "No Recent Documents")
        case .favorites: return String(localized: "No Favorites Yet")
        case .handwritten: return String(localized: "No Handwritten Notes Yet")
        case .pdfs: return String(localized: "No PDFs Yet")
        case .mindMaps: return String(localized: "No Mind Maps Yet")
        }
    }

    private var emptyShelfSubtitle: String? {
        guard currentFolder == nil else { return nil }
        switch selectedSection {
        case .favorites: return String(localized: "Long-press any document to add it to Favorites.")
        case .handwritten: return String(localized: "Create a sketch, flowchart, or Apple Pencil notebook.")
        case .pdfs: return String(localized: "Import PDFs to read, highlight, and study side by side.")
        default: return nil
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            ZStack {
                Circle()
                    .fill(appearance.theme.surface)
                    .frame(width: 76, height: 76)
                    .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                Image(systemName: selectedSection.symbolName)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(appearance.theme.accent.opacity(0.85))
            }

            VStack(spacing: 6) {
                Text(emptyShelfTitle)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                if let sub = emptyShelfSubtitle {
                    Text(sub)
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.mutedInk)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
            }

            HStack(spacing: 10) {
                switch selectedSection {
                case .handwritten:
                    Button { onCreateHandwritten(currentFolder?.url) } label: {
                        Label(String(localized: "New Handwritten Note"), systemImage: "pencil.and.scribble")
                    }
                    .buttonStyle(.borderedProminent)
                case .pdfs:
                    Button { onImportFile(currentFolder?.url) } label: {
                        Label(String(localized: "Import File…"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                case .mindMaps:
                    Button { onCreateMindMap(currentFolder?.url) } label: {
                        Label(String(localized: "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .buttonStyle(.borderedProminent)
                case .favorites:
                    Button(action: onSelectAll) {
                        Label(String(localized: "All Files"), systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.bordered)
                case .all, .recent, .notes, .shortNotes:
                    Button { onCreateNote(currentFolder?.url) } label: {
                        Label(String(localized: "New Note"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    Button { onCreateStarterGuide(currentFolder?.url) } label: {
                        Label(String(localized: "Create Starter Guide"), systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(32)
    }
}


struct IPadFileTagEditorSheet: View {
    let fileURL: URL
    let suggestedWorkspaceTags: [String]
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var tags: [String] = []
    @State private var draftTag = ""
    @State private var errorMessage: String?
    @State private var isLoadingTags = true
    @State private var loadFailed = false
    @State private var isSaving = false

    private var availableSuggestions: [String] {
        let active = Set(tags.map { $0.lowercased() })
        return suggestedWorkspaceTags
            .filter { !active.contains($0.lowercased()) }
            .prefix(18)
            .map { $0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    headerSection
                    inputSection
                    currentTagsSection
                    if !availableSuggestions.isEmpty {
                        suggestionsSection
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(20)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Manage Tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                        .accessibilityIdentifier("leafspan.tagEditor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save Tags")) { saveAndDismiss() }
                        .fontWeight(.semibold)
                        .disabled(isLoadingTags || loadFailed || isSaving)
                        .accessibilityIdentifier("leafspan.tagEditor.save")
                }
            }
        }
        .task { await loadInitialTags() }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(fileURL.deletingPathExtension().lastPathComponent)
                .font(.headline)
                .foregroundStyle(appearance.theme.ink)
                .lineLimit(1)
            Text(String(localized: "Tags are saved directly into the Markdown file's YAML frontmatter."))
                .font(.footnote)
                .foregroundStyle(appearance.theme.secondaryInk)
        }
    }

    private var inputSection: some View {
        HStack(spacing: 10) {
            TextField(String(localized: "Add tag (comma-separated)…"), text: $draftTag)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                .onSubmit { commitDraftTag() }
                .accessibilityIdentifier("leafspan.tagEditor.input")

            Button(String(localized: "Add")) { commitDraftTag() }
                .buttonStyle(.borderedProminent)
                .tint(appearance.theme.accent)
                .disabled(draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("leafspan.tagEditor.add")
        }
    }

    private var currentTagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Current Tags"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            if isLoadingTags {
                ProgressView()
                    .controlSize(.small)
                    .padding(.vertical, 4)
            } else if tags.isEmpty {
                Text(String(localized: "No tags yet"))
                    .font(.subheadline)
                    .foregroundStyle(appearance.theme.mutedInk)
                    .padding(.vertical, 4)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            HStack(spacing: 5) {
                                Text("#\(tag)")
                                    .font(.subheadline.weight(.medium))
                                Button {
                                    tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Remove Tag"))
                                .accessibilityIdentifier("leafspan.tagEditor.remove.\(tag)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(appearance.theme.accent.opacity(0.14), in: Capsule())
                            .foregroundStyle(appearance.theme.accent)
                        }
                    }
                }
            }
        }
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "Workspace Tags (tap to add)"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.mutedInk)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableSuggestions, id: \.self) { suggestion in
                        Button {
                            tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + [suggestion])
                        } label: {
                            Text("+ #\(suggestion)")
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(appearance.theme.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                                .foregroundStyle(appearance.theme.ink)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func commitDraftTag() {
        let parts = draftTag
            .replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map(String.init)
        tags = LeafspanFrontmatterTagEditor.normalizedTags(tags + parts)
        draftTag = ""
    }

    private func loadInitialTags() async {
        isLoadingTags = true
        loadFailed = false
        errorMessage = nil
        let targetURL = fileURL
        await IPadMarkdownSaveCoordinator.shared.waitForPendingSaves(at: targetURL)
        guard !Task.isCancelled else { return }
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try LeafspanFrontmatterTagEditor.loadTags(from: targetURL)
            }.value
            guard !Task.isCancelled else { return }
            tags = loaded
            loadFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            loadFailed = true
            errorMessage = error.localizedDescription
        }
        isLoadingTags = false
    }

    private func saveAndDismiss() {
        guard !isLoadingTags, !loadFailed, !isSaving else { return }
        if !draftTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commitDraftTag()
        }
        isSaving = true
        let tagsToSave = tags
        let targetURL = fileURL
        Task {
            do {
                let updated = try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(at: targetURL) { url in
                    try LeafspanFrontmatterTagEditor.saveTags(tagsToSave, to: url)
                }
                isSaving = false
                onSaved(updated)
                dismiss()
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
