private enum IPadSidebarFilter: String, CaseIterable, Identifiable {
    case all, recent, favorites, notes, pdfs, mindMaps
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .recent: String(localized: "Recent")
        case .favorites: String(localized: "Favorites")
        case .notes: String(localized: "Notes")
        case .pdfs: String(localized: "PDFs")
        case .mindMaps: String(localized: "Mind Maps")
        }
    }
    func matches(_ kind: LeafspanDocumentKind) -> Bool {
        switch self {
        case .all, .recent, .favorites: return true
        case .notes: return kind == .markdown
        case .pdfs: return kind == .pdf
        case .mindMaps: return kind == .mindMap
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

    var body: some View {
        GeometryReader { proxy in
            let layout = LeafspanAdaptiveLayout.resolve(width: proxy.size.width)

            NavigationSplitView(
                columnVisibility: $columnVisibility,
                preferredCompactColumn: $preferredCompactColumn
            ) {
                sidebarColumn(layout: layout)
                    .navigationSplitViewColumnWidth(
                        min: 268,
                        ideal: 308,
                        max: 370
                    )
            } detail: {
                detailColumn(layout: layout)
            }
            .navigationSplitViewStyle(.balanced)
            .background(appearance.theme.canvas)
            .task(id: layout.paneClass) {
                applyColumnLayout(layout)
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
                applyColumnLayout(layout)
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
                if layout.paneClass == .compact {
                    preferredCompactColumn = selectedID == nil ? .sidebar : .detail
                }
            }
            .onChange(of: foundation.interaction.layout) { _, _ in
                applyColumnLayout(layout)
            }
            .onChange(of: foundation.interaction.navigation) { _, _ in
                applyColumnLayout(layout)
            }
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

    private func applyColumnLayout(_ layout: LeafspanAdaptiveLayout) {
        guard workspace.root != nil else {
            columnVisibility = .detailOnly
            preferredCompactColumn = .detail
            return
        }

        if foundation.isContentFocused || foundation.isSplit {
            columnVisibility = .detailOnly
            preferredCompactColumn = .detail
            return
        }

        switch layout.paneClass {
        case .expanded, .balanced:
            columnVisibility = .all
        case .compact:
            columnVisibility = .automatic
        }

        preferredCompactColumn = workspace.selectedDocument == nil
            ? .sidebar
            : .detail
    }

    @ViewBuilder
    private func sidebarColumn(layout: LeafspanAdaptiveLayout) -> some View {
        VStack(spacing: 0) {
            if workspace.root != nil {
                sidebarSearchField
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, hasMultipleDocumentTypes ? 6 : 10)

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
                    Button {
                        platform.requestQuickOpen()
                    } label: {
                        Image(systemName: "command")
                    }
                    .accessibilityLabel(String(localized: "Quick Open"))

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
                .font(.system(size: 14, weight: .medium))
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
                        .font(.system(size: 15))
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear Search"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(appearance.theme.canvas.opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
        )
    }


    private var hasMultipleDocumentTypes: Bool {
        let stats = workspace.workspaceStats
        let present = [stats.notes > 0, stats.pdfs > 0, stats.mindMaps > 0].filter { $0 }.count
        return present >= 2
    }

    private var availableSidebarFilters: [IPadSidebarFilter] {
        let stats = workspace.workspaceStats
        var filters: [IPadSidebarFilter] = [.all, .recent]
        if !workspace.favoriteDocuments.isEmpty {
            filters.append(.favorites)
        }
        if hasMultipleDocumentTypes {
            if stats.notes > 0 { filters.append(.notes) }
            if stats.pdfs > 0 { filters.append(.pdfs) }
            if stats.mindMaps > 0 { filters.append(.mindMaps) }
        }
        return filters
    }

    private var filteredDocuments: [LeafspanDocument] {
        switch sidebarFilter {
        case .all:
            return workspace.documents
        case .recent:
            return workspace.recentDocuments
        case .favorites:
            return workspace.favoriteDocuments
        case .notes, .pdfs, .mindMaps:
            return workspace.flattenedOpenableDocuments.filter { sidebarFilter.matches($0.kind) }
        }
    }

    private var sidebarFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(availableSidebarFilters) { filter in
                    let active = sidebarFilter == filter
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            sidebarFilter = filter
                        }
                    } label: {
                        Text(filter.title)
                            .font(.caption.weight(active ? .semibold : .medium))
                            .foregroundStyle(active ? appearance.theme.ink : appearance.theme.secondaryInk)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(active ? appearance.theme.selectionFill : appearance.theme.canvas.opacity(0.6))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(active ? appearance.theme.accent.opacity(0.4) : appearance.theme.hairline, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
        }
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
            if workspace.documents.isEmpty {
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
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(appearance.theme.sidebarCanvas)
    }

    private func fileTreeRow(_ item: LeafspanDocument) -> some View {
        let isSelected = workspace.selectedDocument?.id == item.id
        return Button {
            guard item.kind.opensInsideLeafspan else { return }
            workspace.selectedDocument = item
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.kind.iPadSymbolName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(item.kind.iPadTint(theme: appearance.theme))
                    .frame(width: 20, alignment: .center)

                Text(item.name)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.ink.opacity(0.88))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 6)

                if item.kind.opensInsideLeafspan, workspace.isFavorite(item) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appearance.theme.accent.opacity(0.85))
                }

                if item.kind == .folder, !item.children.isEmpty {
                    Text("\(item.children.count)")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(appearance.theme.mutedInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(appearance.theme.hairline.opacity(0.7))
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? appearance.theme.selectionFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.kind.opensInsideLeafspan)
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
    private func detailColumn(layout: LeafspanAdaptiveLayout) -> some View {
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
                    applyColumnLayout(layout)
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
        VStack(spacing: 24) {
            Spacer()

            ZStack {
                Circle()
                    .fill(appearance.theme.accent.opacity(0.10))
                    .frame(width: 96, height: 96)

                Circle()
                    .fill(appearance.theme.accent.opacity(0.16))
                    .frame(width: 68, height: 68)

                Image(systemName: "leaf.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(appearance.theme.accent)
            }

            VStack(spacing: 10) {
                Text("Leafspan")
                    .font(.system(size: 32, weight: .bold, design: appearance.fontStyle.fontDesign))
                    .foregroundStyle(appearance.theme.ink)

                Text(String(localized: "Choose a folder from Files or iCloud Drive to start."))
                    .font(.body)
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            Button(action: onOpenWorkspace) {
                Label(String(localized: "Open Workspace…"), systemImage: "folder.badge.plus")
                    .font(.headline.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 13)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.top, 4)

            Spacer()
        }
        .padding(32)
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

    @EnvironmentObject private var appearance: IPadAppearanceStore

    private let gridColumns = [
        GridItem(.adaptive(minimum: 210, maximum: 280), spacing: 14),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "leaf.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .frame(width: 34, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(appearance.theme.selectionFill)
                            )

                        Text(workspaceName)
                            .font(.system(size: 28, weight: .bold, design: appearance.fontStyle.fontDesign))
                            .foregroundStyle(appearance.theme.ink)
                    }

                    HStack(spacing: 10) {
                        statPill(count: stats.notes, label: String(localized: "Notes"), symbol: "doc.text")
                        if stats.pdfs > 0 {
                            statPill(count: stats.pdfs, label: String(localized: "PDFs"), symbol: "doc.richtext")
                        }
                        if stats.mindMaps > 0 {
                            statPill(count: stats.mindMaps, label: String(localized: "Mind Maps"), symbol: "point.3.connected.trianglepath.dotted")
                        }

                        Spacer(minLength: 8)

                        Button(action: onCreateNote) {
                            Label(String(localized: "New Note"), systemImage: "plus")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.borderedProminent)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }

                if !recentDocuments.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(String(localized: "Documents"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)

                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 14) {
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

                                        Spacer(minLength: 0)
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 32)
            .padding(.top, 44)
            .padding(.bottom, 40)
        }
        .background(appearance.theme.canvas)
    }

    private func statPill(count: Int, label: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(appearance.theme.secondaryInk)
            Text("\(count)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(appearance.theme.ink)
            Text(label)
                .font(.caption)
                .foregroundStyle(appearance.theme.secondaryInk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(appearance.theme.surface)
        )
    }
}

private extension LeafspanDocument {
    var outlineChildren: [LeafspanDocument]? {
        kind == .folder ? children : nil
    }
}
