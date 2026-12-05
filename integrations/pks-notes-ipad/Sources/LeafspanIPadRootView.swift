import LeafspanShared
import SwiftUI
import UniformTypeIdentifiers

struct LeafspanIPadRootView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState

    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .detail
    @State private var navigation = LeafspanNavigationState()

    var body: some View {
        GeometryReader { proxy in
            let layout = LeafspanAdaptiveLayout.resolve(width: proxy.size.width)

            NavigationSplitView(
                columnVisibility: $columnVisibility,
                preferredCompactColumn: $preferredCompactColumn
            ) {
                List {
                    Section {
                        sidebarButton(
                            section: .files,
                            title: String(localized: "Files"),
                            symbol: "doc.text"
                        )
                        sidebarButton(
                            section: .search,
                            title: String(localized: "Search"),
                            symbol: "magnifyingglass"
                        )
                    } header: {
                        Text(String(localized: "Workspace"))
                    }

                    Section {
                        Button {
                            platform.requestWorkspacePicker()
                        } label: {
                            Label(
                                workspace.root == nil
                                    ? String(localized: "Open Workspace…")
                                    : String(localized: "Switch Workspace…"),
                                systemImage: "folder"
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .navigationTitle("Leafspan")
                .listStyle(.sidebar)
                .navigationSplitViewColumnWidth(
                    min: 188,
                    ideal: 220,
                    max: 260
                )
            } content: {
                workspaceColumn(layout: layout)
                    .navigationSplitViewColumnWidth(
                        min: 270,
                        ideal: 320,
                        max: 390
                    )
            } detail: {
                detailColumn(layout: layout)
            }
            .navigationSplitViewStyle(.balanced)
            .task(id: layout.paneClass) {
                applyColumnLayout(layout)
            }
            .onChange(of: workspace.root) { _, newRoot in
                if newRoot == nil {
                    foundation.activatePrimary(nil)
                    foundation.showNavigation()
                }
                applyColumnLayout(layout)
            }
            .onChange(of: workspace.selectedDocument?.id) { _, selectedID in
                foundation.activatePrimary(workspace.selectedDocument)
                if layout.paneClass != .expanded {
                    preferredCompactColumn = selectedID == nil ? .content : .detail
                }
            }
            .onChange(of: foundation.interaction.layout) { _, _ in
                applyColumnLayout(layout)
            }
            .onChange(of: foundation.interaction.navigation) { _, _ in
                applyColumnLayout(layout)
            }
        }
        .task {
            workspace.restoreLastWorkspaceIfAvailable()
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
            // iPad foundation V2 defaults to workspace navigation + document.
            // The global sidebar is secondary and can be surfaced on demand later.
            columnVisibility = .doubleColumn
        case .compact:
            columnVisibility = .automatic
        }

        preferredCompactColumn = workspace.selectedDocument == nil
            ? .content
            : .detail
    }

    private func sidebarButton(
        section: LeafspanPrimarySection,
        title: String,
        symbol: String
    ) -> some View {
        Button {
            navigation.section = section
            preferredCompactColumn = .content
        } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(
            navigation.section == section
                ? Color.accentColor.opacity(0.10)
                : Color.clear
        )
        .accessibilityAddTraits(
            navigation.section == section ? .isSelected : []
        )
    }

    @ViewBuilder
    private func detailColumn(layout: LeafspanAdaptiveLayout) -> some View {
        if workspace.root == nil {
            ContentUnavailableView {
                Label(String(localized: "No Workspace"), systemImage: "folder")
            } description: {
                Text(String(localized: "Choose a folder from Files or iCloud Drive to start."))
            } actions: {
                Button(String(localized: "Open Workspace…")) {
                    platform.requestWorkspacePicker()
                }
            }
        } else {
            LeafspanDocumentDetail(
                document: workspace.selectedDocument,
                workspaceRoot: workspace.root,
                onStudyModeChange: { active in
                    foundation.setStudyModeActive(active)
                    applyColumnLayout(layout)
                }
            )
        }
    }

    @ViewBuilder
    private func workspaceColumn(
        layout: LeafspanAdaptiveLayout
    ) -> some View {
        Group {
            switch navigation.section {
            case .files:
                List(selection: Binding(
                get: { workspace.selectedDocument?.id },
                set: { id in
                    guard let document = findDocument(id: id, in: workspace.documents),
                          document.kind.opensInsideLeafspan
                    else { return }
                    workspace.selectedDocument = document
                }
            )) {
                if workspace.root == nil {
                    ContentUnavailableView {
                        Label(String(localized: "No Workspace"), systemImage: "folder")
                    } description: {
                        Text(String(localized: "Choose a folder from Files or iCloud Drive to start."))
                    } actions: {
                        Button(String(localized: "Open Workspace…")) {
                            platform.requestWorkspacePicker()
                        }
                    }
                } else {
                    OutlineGroup(workspace.documents, children: \.outlineChildren) { item in
                        HStack(spacing: 10) {
                            Image(systemName: item.kind.symbolName)
                                .frame(width: 18)
                                .foregroundStyle(
                                    item.kind == .folder ? .secondary : .primary
                                )

                            Text(item.name)
                                .foregroundStyle(.primary)
                                .lineLimit(nil)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 8)
                        }
                        .tag(item.id)
                        .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle(workspace.root?.lastPathComponent ?? String(localized: "Files"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        workspace.refresh()
                    } label: {
                        Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                    }
                    .disabled(workspace.root == nil)

                    Button {
                        platform.requestWorkspacePicker()
                    } label: {
                        Label(String(localized: "Open Workspace…"), systemImage: "folder.badge.plus")
                    }
                }
            }

            case .search:
                searchColumn
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                        Button {
                            navigation.section = .files
                            preferredCompactColumn = .content
                        } label: {
                            Label(String(localized: "Files"), systemImage: "doc.text")
                        }

                        Button {
                            navigation.section = .search
                            preferredCompactColumn = .content
                        } label: {
                            Label(String(localized: "Search"), systemImage: "magnifyingglass")
                        }

                        Divider()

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
                        Label(
                            navigation.section == .files
                                ? String(localized: "Files")
                                : String(localized: "Search"),
                            systemImage: navigation.section == .files
                                ? "doc.text"
                                : "magnifyingglass"
                        )
                    }
                    .accessibilityLabel(String(localized: "Workspace"))
            }
        }
    }

    @ViewBuilder
    private var searchColumn: some View {
        Group {
            if workspace.root == nil {
                ContentUnavailableView {
                    Label(String(localized: "No Workspace"), systemImage: "folder")
                } description: {
                    Text(String(localized: "Choose a folder from Files or iCloud Drive to start."))
                } actions: {
                    Button(String(localized: "Open Workspace…")) {
                        platform.requestWorkspacePicker()
                    }
                }
            } else if workspace.searchQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty {
                ContentUnavailableView(
                    String(localized: "Search"),
                    systemImage: "magnifyingglass",
                    description: Text(
                        String(localized: "Type to search file names and Markdown content.")
                    )
                )
            } else if workspace.isSearching && workspace.searchResult.hits.isEmpty {
                ProgressView()
                    .controlSize(.large)
            } else if workspace.searchResult.hits.isEmpty {
                ContentUnavailableView(
                    String(localized: "No Results"),
                    systemImage: "magnifyingglass",
                    description: Text(String(localized: "No matching notes found."))
                )
            } else {
                List {
                    ForEach(workspace.searchResult.hits) { hit in
                        Button {
                            workspace.openSearchHit(hit)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hit.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if let snippet = hit.snippet,
                                   !snippet.trimmingCharacters(
                                    in: .whitespacesAndNewlines
                                   ).isEmpty {
                                    Text(snippet)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                Text(hit.sourceLocation)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            .frame(
                                maxWidth: .infinity,
                                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget,
                                alignment: .leading
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if workspace.searchResult.coverage.limited {
                        Text(String(
                            localized: "Search was limited to keep the workspace responsive."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(String(localized: "Search"))
        .searchable(
            text: Binding(
                get: { workspace.searchQuery },
                set: { workspace.updateSearch($0) }
            ),
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: String(localized: "Search notes")
        )
    }

    private func findDocument(id: String?, in documents: [LeafspanDocument]) -> LeafspanDocument? {
        guard let id else { return nil }
        for document in documents {
            if document.id == id {
                return document
            }
            if let child = findDocument(id: id, in: document.children) {
                return child
            }
        }
        return nil
    }
}

private extension LeafspanDocument {
    var outlineChildren: [LeafspanDocument]? {
        kind == .folder ? children : nil
    }
}

private extension LeafspanDocumentKind {
    var symbolName: String {
        switch self {
        case .folder:
            "folder"
        case .markdown:
            "doc.text"
        case .pdf:
            "doc.richtext"
        case .image:
            "photo"
        case .mindMap:
            "point.3.connected.trianglepath.dotted"
        case .other:
            "doc"
        }
    }
}
