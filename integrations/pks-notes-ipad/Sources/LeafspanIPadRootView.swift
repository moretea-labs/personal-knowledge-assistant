private enum IPadSidebarFilter: String, CaseIterable, Identifiable {
    case all, recent, favorites
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .recent: String(localized: "Recent")
        case .favorites: String(localized: "Favorites")
        }
    }
}

import LeafspanShared
import SwiftUI
import UniformTypeIdentifiers

struct LeafspanIPadRootView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .detail
    @State private var isCreatingNote = false
    @State private var newNoteTitle = ""
    @State private var isCreatingMindMap = false
    @State private var newMindMapTitle = ""
    @State private var isCreatingHandwritten = false
    @State private var newHandwrittenTitle = ""
    @State private var showsAppearancePopover = false
    @State private var renamingDocument: LeafspanDocument?
    @State private var renameDocumentTitle = ""
    @State private var deletingDocument: LeafspanDocument?
    @State private var sidebarFilter: IPadSidebarFilter = .all

    private var isSearchActive: Bool {
        !workspace.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isCompactLayout: Bool {
        horizontalSizeClass == .compact
    }

    var body: some View {
        NavigationSplitView(
            columnVisibility: $columnVisibility,
            preferredCompactColumn: $preferredCompactColumn
        ) {
            sidebarColumn()
                .navigationSplitViewColumnWidth(
                    min: 272,
                    ideal: 304,
                    max: 360
                )
        } detail: {
            detailColumn()
        }
        .navigationSplitViewStyle(.balanced)
        .background(appearance.theme.canvas)
        .task(id: horizontalSizeClass) {
            applyColumnLayout()
        }
        .onChange(of: workspace.root) { _, newRoot in
            if newRoot == nil {
                foundation.bindWorkspace(root: nil, documents: [])
                foundation.activatePrimary(nil)
                foundation.showNavigation()
            } else if let restored = foundation.bindWorkspace(root: newRoot, documents: workspace.documents),
                      workspace.selectedDocument == nil {
                workspace.selectedDocument = restored
            }
            applyColumnLayout(forceShowSidebar: newRoot != nil)
        }
        .onChange(of: workspace.documents) { _, newDocs in
            if let root = workspace.root,
               let restored = foundation.bindWorkspace(root: root, documents: newDocs),
               workspace.selectedDocument == nil {
                workspace.selectedDocument = restored
            }
        }
        .onChange(of: workspace.selectedDocument?.id) { _, selectedID in
            foundation.activatePrimary(workspace.selectedDocument)
            if isCompactLayout {
                preferredCompactColumn = selectedID == nil ? .sidebar : .detail
            }
        }
        .onChange(of: foundation.interaction.layout) { oldLayout, newLayout in
            applyColumnLayout(forceShowSidebar: oldLayout == .split && newLayout != .split)
        }
        .onChange(of: foundation.interaction.navigation) { _, _ in
            applyColumnLayout()
        }
        .onChange(of: platform.isNewNoteRequested) { _, requested in
            guard requested else { return }
            platform.isNewNoteRequested = false
            guard workspace.root != nil else {
                platform.requestWorkspacePicker()
                return
            }
            newNoteTitle = ""
            isCreatingNote = true
        }
        .task {
            workspace.restoreLastWorkspaceIfAvailable()
        }
        .fileImporter(
            isPresented: $platform.isDocumentImporterPresented,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    workspace.importDocument(from: url)
                }
            case .failure(let error):
                workspace.errorMessage = error.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $platform.isWorkspacePickerPresented,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    workspace.openWorkspace(url)
                }
            case .failure(let error):
                workspace.errorMessage = error.localizedDescription
            }
        }
        .sheet(item: $platform.shareRequest) { request in
            IPadActivityView(items: request.items)
        }
        .sheet(isPresented: $platform.isQuickOpenPresented) {
            IPadQuickOpenSheet()
                .environmentObject(workspace)
                .environmentObject(appearance)
                .presentationDetents([.medium, .large])
        }
        .alert(
            String(localized: "New Note"),
            isPresented: $isCreatingNote
        ) {
            TextField(String(localized: "Note Title"), text: $newNoteTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                newNoteTitle = ""
            }
            Button(String(localized: "Create")) {
                let title = newNoteTitle
                newNoteTitle = ""
                if let created = workspace.createNewNote(title: title) {
                    foundation.updateSession(document: created) { session in
                        session.presentationMode = .edit
                    }
                }
            }
        }
        .alert(
            String(localized: "New Mind Map"),
            isPresented: $isCreatingMindMap
        ) {
            TextField(String(localized: "Mind Map Title"), text: $newMindMapTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                newMindMapTitle = ""
            }
            Button(String(localized: "Create")) {
                let title = newMindMapTitle
                newMindMapTitle = ""
                if let created = workspace.createNewMindMap(title: title) {
                    foundation.updateSession(document: created) { session in
                        session.presentationMode = .mindMap
                    }
                }
            }
        }
        .alert(
            String(localized: "New Handwritten Note"),
            isPresented: $isCreatingHandwritten
        ) {
            TextField(String(localized: "Note Title"), text: $newHandwrittenTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                newHandwrittenTitle = ""
            }
            Button(String(localized: "Create")) {
                let title = newHandwrittenTitle
                newHandwrittenTitle = ""
                Task { await workspace.createNewHandwrittenNote(title: title) }
            }
        }
        .alert(
            String(localized: "Rename Document"),
            isPresented: Binding(
                get: { renamingDocument != nil },
                set: { if !$0 { renamingDocument = nil } }
            )
        ) {
            TextField(String(localized: "Document Name"), text: $renameDocumentTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                renamingDocument = nil
            }
            Button(String(localized: "Rename")) {
                if let doc = renamingDocument {
                    workspace.renameDocument(doc, to: renameDocumentTitle)
                }
                renamingDocument = nil
            }
        }
        .confirmationDialog(
            String(localized: "Delete Document?"),
            isPresented: Binding(
                get: { deletingDocument != nil },
                set: { if !$0 { deletingDocument = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Delete"), role: .destructive) {
                if let doc = deletingDocument {
                    workspace.deleteDocument(doc)
                }
                deletingDocument = nil
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                deletingDocument = nil
            }
        } message: {
            Text(deletingDocument?.name ?? "")
        }
        .alert(
            String(localized: "Unable to Open Workspace"),
            isPresented: Binding(
                get: { workspace.errorMessage != nil },
                set: { if !$0 { workspace.errorMessage = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                workspace.errorMessage = nil
            }
        } message: {
            Text(workspace.errorMessage ?? "")
        }
    }

    private func applyColumnLayout(forceShowSidebar: Bool = false) {
        guard workspace.root != nil else {
            columnVisibility = .detailOnly
            preferredCompactColumn = .detail
            return
        }

        if foundation.isSplit {
            columnVisibility = .detailOnly
            preferredCompactColumn = .detail
            return
        }

        if forceShowSidebar || columnVisibility == .automatic {
            columnVisibility = isCompactLayout ? .automatic : .all
        }

        preferredCompactColumn = workspace.selectedDocument == nil
            ? .sidebar
            : .detail
    }

    @ViewBuilder
    private func sidebarColumn() -> some View {
        VStack(spacing: 0) {
            if workspace.root != nil {
                sidebarSearchField
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 8)

                if !isSearchActive {
                    sidebarFilterStrip
                        .padding(.bottom, 8)
                }
            }

            if workspace.root == nil {
                sidebarNoWorkspace
            } else if isSearchActive {
                searchResultsList
            } else {
                fileTreeList
            }
        }
        .background(appearance.theme.sidebarCanvas)
        .navigationTitle(workspace.root?.lastPathComponent ?? "Leafspan")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if workspace.root != nil {
                    Menu {
                        Button {
                            newNoteTitle = ""
                            isCreatingNote = true
                        } label: {
                            Label(String(localized: "New Text Note"), systemImage: "doc.badge.plus")
                        }

                        Button {
                            newHandwrittenTitle = ""
                            isCreatingHandwritten = true
                        } label: {
                            Label(String(localized: "New Handwritten Note"), systemImage: "pencil.and.scribble")
                        }

                        Button {
                            newMindMapTitle = ""
                            isCreatingMindMap = true
                        } label: {
                            Label(String(localized: "New Mind Map"), systemImage: "point.3.connected.trianglepath.dotted")
                        }

                        Divider()

                        Button {
                            platform.requestDocumentImporter()
                        } label: {
                            Label(String(localized: "Import File…"), systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(String(localized: "New"))
                }

                Menu {
                    if workspace.root != nil {
                        Button {
                            platform.requestQuickOpen()
                        } label: {
                            Label(String(localized: "Quick Open"), systemImage: "magnifyingglass")
                        }

                        Button {
                            workspace.refresh()
                        } label: {
                            Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                        }

                        Divider()
                    }

                    Button {
                        platform.requestWorkspacePicker()
                    } label: {
                        Label(
                            workspace.root == nil
                                ? String(localized: "Open Workspace…")
                                : String(localized: "Switch Workspace…"),
                            systemImage: "folder"
                        )
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(String(localized: "Workspace"))
            }
        }
    }

    private var sidebarSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(appearance.theme.mutedInk)

            TextField(
                String(localized: "Search notes"),
                text: Binding(
                    get: { workspace.searchQuery },
                    set: { workspace.updateSearch($0) }
                )
            )
            .font(.subheadline)
            .foregroundStyle(appearance.theme.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)

            if isSearchActive {
                Button {
                    workspace.updateSearch("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14.5))
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear Search"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(appearance.theme.canvas.opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(appearance.theme.hairline.opacity(0.85), lineWidth: 0.5)
        )
    }

    private var filteredDocuments: [LeafspanDocument] {
        switch sidebarFilter {
        case .all:
            return workspace.documents
        case .recent:
            return workspace.recentDocuments
        case .favorites:
            return workspace.favoriteDocuments
        }
    }

    private var sidebarFilterStrip: some View {
        HStack(spacing: 4) {
            ForEach(IPadSidebarFilter.allCases) { filter in
                let isActive = sidebarFilter == filter
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        sidebarFilter = filter
                    }
                } label: {
                    Text(filter.title)
                        .font(.caption.weight(isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? appearance.theme.ink : appearance.theme.secondaryInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isActive ? appearance.theme.canvas : Color.clear)
                                .shadow(color: isActive ? Color.black.opacity(0.05) : .clear, radius: 2, y: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(appearance.theme.ink.opacity(0.045))
        )
        .padding(.horizontal, 14)
    }

    private var sidebarNoWorkspace: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "folder")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(appearance.theme.mutedInk)
            Text(String(localized: "No Workspace"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(appearance.theme.secondaryInk)
            Button(String(localized: "Open Workspace…")) {
                platform.requestWorkspacePicker()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            Spacer()
        }
        .padding(20)
    }

    private var fileTreeList: some View {
        List {
            if workspace.isLoadingWorkspace && workspace.documents.isEmpty {
                HStack(spacing: 10) {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                    Spacer()
                }
                .padding(.vertical, 32)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if workspace.documents.isEmpty {
                VStack(spacing: 10) {
                    Text(String(localized: "This folder is empty."))
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.secondaryInk)
                    Button {
                        newNoteTitle = ""
                        isCreatingNote = true
                    } label: {
                        Label(String(localized: "New Note"), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                OutlineGroup(filteredDocuments, children: \.outlineChildren) { item in
                    fileTreeRow(item)
                        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(appearance.theme.sidebarCanvas)
    }

    private func fileTreeRow(_ item: LeafspanDocument) -> some View {
        let isSelected = workspace.selectedDocument?.id == item.id
        let isFolder = item.kind == .folder
        let rowContent = HStack(spacing: 10) {
            Image(systemName: item.kind.iPadSymbolName)
                .font(.system(size: 14, weight: isSelected || isFolder ? .semibold : .regular))
                .foregroundStyle(
                    isSelected
                        ? appearance.theme.accent
                        : item.kind.iPadTint(theme: appearance.theme)
                )
                .frame(width: 20, alignment: .center)

            Text(item.name)
                .font(.subheadline.weight(isSelected ? .semibold : (isFolder ? .medium : .regular)))
                .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.ink.opacity(isFolder ? 0.92 : 0.85))
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 6)

            if item.kind.opensInsideLeafspan, workspace.isFavorite(item) {
                Image(systemName: "star.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent.opacity(0.85))
            }

            if isFolder, !item.children.isEmpty {
                Text("\(item.children.count)")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(appearance.theme.mutedInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(appearance.theme.ink.opacity(0.055))
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(minHeight: 40, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? appearance.theme.selectionFill : Color.clear)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(appearance.theme.accent)
                    .frame(width: 3, height: 18)
                    .padding(.leading, 2)
            }
        }
        .contentShape(Rectangle())

        return Group {
            if item.kind.opensInsideLeafspan {
                Button {
                    workspace.selectedDocument = item
                } label: {
                    rowContent
                }
                .buttonStyle(.plain)
            } else {
                rowContent
            }
        }
        .contextMenu {
            if item.kind.opensInsideLeafspan {
                Button {
                    workspace.toggleFavorite(item)
                } label: {
                    Label(
                        workspace.isFavorite(item)
                            ? String(localized: "Remove Favorite")
                            : String(localized: "Add to Favorites"),
                        systemImage: workspace.isFavorite(item) ? "star.slash" : "star"
                    )
                }

                Divider()

                Button {
                    renameDocumentTitle = item.name
                    renamingDocument = item
                } label: {
                    Label(String(localized: "Rename"), systemImage: "pencil")
                }

                Button {
                    platform.share(url: item.url)
                } label: {
                    Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                }

                Divider()

                Button(role: .destructive) {
                    deletingDocument = item
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var searchResultsList: some View {
        if workspace.isSearching && workspace.searchResult.hits.isEmpty {
            VStack {
                Spacer()
                ProgressView()
                    .controlSize(.regular)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else if workspace.searchResult.hits.isEmpty {
            VStack(spacing: 10) {
                Spacer()
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(appearance.theme.mutedInk)
                Text(String(localized: "No Results"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                Text(String(localized: "No matching notes found."))
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        } else {
            List {
                ForEach(workspace.searchResult.hits) { hit in
                    let isSelected = workspace.selectedDocument?.url.standardizedFileURL.path == hit.localFileURL?.standardizedFileURL.path
                    Button {
                        workspace.openSearchHit(hit)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(highlightedText(hit.title))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .lineLimit(1)

                            if !hit.sourceLocation.isEmpty {
                                Text(hit.sourceLocation)
                                    .font(.caption2)
                                    .foregroundStyle(appearance.theme.mutedInk)
                                    .lineLimit(1)
                            }

                            if let snippet = hit.snippet, !snippet.isEmpty {
                                Text(highlightedText(snippet))
                                    .font(.caption)
                                    .foregroundStyle(appearance.theme.secondaryInk)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                            alignment: .leading
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSelected ? appearance.theme.selectionFill : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if workspace.searchResult.coverage.limited {
                    Text(String(localized: "Search was limited to keep the workspace responsive."))
                        .font(.caption)
                        .foregroundStyle(appearance.theme.mutedInk)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(appearance.theme.sidebarCanvas)
        }
    }

    @ViewBuilder
    private func detailColumn() -> some View {
        if workspace.root == nil {
            IPadWelcomeStudioView(
                onOpenWorkspace: { platform.requestWorkspacePicker() }
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    appearanceToolbarButton
                }
            }
        } else if workspace.selectedDocument == nil {
            IPadWorkspaceOverviewView(
                workspaceName: workspace.root?.lastPathComponent ?? "Leafspan",
                stats: workspace.workspaceStats,
                recentDocuments: Array(workspace.recentDocuments.prefix(6)),
                onSelectDocument: { workspace.selectedDocument = $0 },
                onCreateNote: {
                    newNoteTitle = ""
                    isCreatingNote = true
                },
                onCreateHandwritten: {
                    newHandwrittenTitle = ""
                    isCreatingHandwritten = true
                },
                onCreateMindMap: {
                    newMindMapTitle = ""
                    isCreatingMindMap = true
                }
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    appearanceToolbarButton
                }
            }
        } else {
            IPadDocumentHost(
                document: workspace.selectedDocument,
                workspaceRoot: workspace.root,
                onStudyModeChange: { _ in
                    applyColumnLayout()
                }
            )
        }
    }

    private var appearanceToolbarButton: some View {
        Button {
            showsAppearancePopover.toggle()
        } label: {
            Image(systemName: "textformat.size")
        }
        .accessibilityLabel(String(localized: "Appearance"))
        .popover(isPresented: $showsAppearancePopover) {
            IPadAppearancePopover()
                .environmentObject(appearance)
        }
    }

    private func highlightedText(_ source: String) -> AttributedString {
        let pieces = LeafspanMatchHighlighter.pieces(
            in: source,
            query: workspace.searchQuery
        )
        var result = AttributedString()
        for piece in pieces {
            var part = AttributedString(piece.text)
            if piece.matched {
                part.backgroundColor = appearance.theme.accent.opacity(0.22)
                part.foregroundColor = appearance.theme.ink
            }
            result.append(part)
        }
        return result
    }
}

private struct IPadWelcomeStudioView: View {
    let onOpenWorkspace: () -> Void
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(appearance.theme.surface)
                    .frame(width: 92, height: 92)
                    .rotationEffect(.degrees(-7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                    )

                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(appearance.theme.canvas)
                    .frame(width: 92, height: 92)
                    .shadow(color: Color.black.opacity(0.07), radius: 16, y: 8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(appearance.theme.hairline, lineWidth: 1)
                    )

                Image(systemName: "leaf.fill")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(appearance.theme.accent)
            }

            VStack(spacing: 10) {
                Text("Leafspan")
                    .font(.system(size: 34, weight: .bold, design: appearance.fontStyle.fontDesign))
                    .tracking(-0.5)
                    .foregroundStyle(appearance.theme.ink)

                Text(String(localized: "Choose a folder from Files or iCloud Drive to start."))
                    .font(.body)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }

            Button(action: onOpenWorkspace) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 16, weight: .semibold))
                    Text(String(localized: "Open Workspace…"))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 13)
                .background(
                    Capsule(style: .continuous)
                        .fill(appearance.theme.accent)
                        .shadow(color: appearance.theme.accent.opacity(0.28), radius: 10, y: 4)
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            Spacer()
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.theme.canvas)
    }
}

private struct IPadWorkspaceOverviewView: View {
    let workspaceName: String
    let stats: IPadWorkspaceCoordinator.WorkspaceStats
    let recentDocuments: [LeafspanDocument]
    let onSelectDocument: (LeafspanDocument) -> Void
    let onCreateNote: () -> Void
    let onCreateHandwritten: () -> Void
    let onCreateMindMap: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore

    private let gridColumns = [
        GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 14),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .frame(width: 38, height: 38)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(appearance.theme.selectionFill)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(workspaceName)
                                .font(.system(size: 28, weight: .bold, design: appearance.fontStyle.fontDesign))
                                .tracking(-0.4)
                                .foregroundStyle(appearance.theme.ink)

                            HStack(spacing: 12) {
                                statText(count: stats.notes, label: String(localized: "Notes"))
                                if stats.pdfs > 0 {
                                    statDot
                                    statText(count: stats.pdfs, label: String(localized: "PDFs"))
                                }
                                if stats.mindMaps > 0 {
                                    statDot
                                    statText(count: stats.mindMaps, label: String(localized: "Mind Maps"))
                                }
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        quickActionButton(
                            title: String(localized: "New Note"),
                            symbol: "doc.badge.plus",
                            primary: true,
                            action: onCreateNote
                        )
                        quickActionButton(
                            title: String(localized: "New Handwritten Note"),
                            symbol: "pencil.and.scribble",
                            primary: false,
                            action: onCreateHandwritten
                        )
                        quickActionButton(
                            title: String(localized: "New Mind Map"),
                            symbol: "point.3.connected.trianglepath.dotted",
                            primary: false,
                            action: onCreateMindMap
                        )
                    }
                    .padding(.top, 2)
                }

                if !recentDocuments.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(String(localized: "Recent"))
                            .font(.caption.weight(.semibold))
                            .textCase(.uppercase)
                            .tracking(0.6)
                            .foregroundStyle(appearance.theme.mutedInk)

                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                            ForEach(recentDocuments) { doc in
                                Button {
                                    onSelectDocument(doc)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: doc.kind.iPadSymbolName)
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundStyle(doc.kind.iPadTint(theme: appearance.theme))
                                            .frame(width: 36, height: 36)
                                            .background(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(appearance.theme.canvas)
                                            )

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(doc.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(appearance.theme.ink)
                                                .lineLimit(1)

                                            Text(doc.url.deletingLastPathComponent().lastPathComponent)
                                                .font(.caption)
                                                .foregroundStyle(appearance.theme.mutedInk)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 4)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 36)
            .padding(.top, 32)
            .padding(.bottom, 44)
        }
        .background(appearance.theme.canvas)
    }

    private var statDot: some View {
        Circle()
            .fill(appearance.theme.mutedInk.opacity(0.45))
            .frame(width: 3, height: 3)
    }

    private func statText(count: Int, label: String) -> some View {
        HStack(spacing: 4) {
            Text("\(count)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(appearance.theme.secondaryInk)
            Text(label)
                .font(.caption)
                .foregroundStyle(appearance.theme.mutedInk)
        }
    }

    private func quickActionButton(
        title: String,
        symbol: String,
        primary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(primary ? Color.white : appearance.theme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule(style: .continuous)
                    .fill(primary ? appearance.theme.accent : appearance.theme.surface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(primary ? Color.clear : appearance.theme.hairline, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }
}

private extension LeafspanDocument {
    var outlineChildren: [LeafspanDocument]? {
        children.isEmpty ? nil : children
    }
}
