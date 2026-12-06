import LeafspanShared
import SwiftUI
import UniformTypeIdentifiers

struct LeafspanIPadRootView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore

    @State private var isCreatingNote = false
    @State private var newNoteTitle = ""
    @State private var isCreatingMindMap = false
    @State private var newMindMapTitle = ""
    @State private var isCreatingHandwritten = false
    @State private var newHandwrittenTitle = ""
    @State private var isCreatingFolder = false
    @State private var newFolderTitle = ""
    @State private var newFolderParentURL: URL?
    @State private var showsAppearancePopover = false
    @State private var renamingDocument: LeafspanDocument?
    @State private var renameDocumentTitle = ""
    @State private var deletingDocument: LeafspanDocument?

    var body: some View {
        ZStack {
            if workspace.root == nil {
                NavigationStack {
                    IPadWelcomeStudioView(
                        onOpenWorkspace: { platform.requestWorkspacePicker() }
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            appearanceToolbarButton
                        }
                    }
                }
                .transition(.opacity)
            } else if let activeDocument = workspace.selectedDocument {
                // Level 2: Dedicated full-screen Document Studio (Reader / Editor / PDF / Handwritten / Mind Map)
                NavigationStack {
                    IPadDocumentHost(
                        document: activeDocument,
                        workspaceRoot: workspace.root,
                        onBackToLibrary: {
                            workspace.selectedDocument = nil
                        }
                    )
                }
                .id(activeDocument.id)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                // Level 1: PDF Expert / Goodnotes-style Library & Function Hub
                IPadLibraryHubView(
                    onOpenDocument: { doc in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            workspace.selectedDocument = doc
                        }
                    },
                    onCreateNote: { parentURL in
                        newFolderParentURL = parentURL
                        newNoteTitle = ""
                        isCreatingNote = true
                    },
                    onCreateHandwritten: { parentURL in
                        newFolderParentURL = parentURL
                        newHandwrittenTitle = ""
                        isCreatingHandwritten = true
                    },
                    onCreateMindMap: { parentURL in
                        newFolderParentURL = parentURL
                        newMindMapTitle = ""
                        isCreatingMindMap = true
                    },
                    onCreateFolder: { parentURL in
                        newFolderParentURL = parentURL
                        newFolderTitle = ""
                        isCreatingFolder = true
                    },
                    onImportFile: { parentURL in
                        newFolderParentURL = parentURL
                        platform.requestDocumentImporter()
                    },
                    onRenameDocument: { doc in
                        renameDocumentTitle = doc.name
                        renamingDocument = doc
                    },
                    onDeleteDocument: { doc in
                        deletingDocument = doc
                    }
                )
                .transition(.opacity)
            }
        }
        .background(appearance.theme.canvas.ignoresSafeArea())
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: workspace.selectedDocument?.id)
        .onChange(of: workspace.root) { _, newRoot in
            if newRoot == nil {
                foundation.bindWorkspace(root: nil, documents: [])
                foundation.activatePrimary(nil)
            } else {
                foundation.bindWorkspace(root: newRoot, documents: workspace.documents)
            }
        }
        .onChange(of: workspace.documents) { _, newDocs in
            if let root = workspace.root {
                foundation.bindWorkspace(root: root, documents: newDocs)
            }
        }
        .onChange(of: workspace.selectedDocument?.id) { _, _ in
            foundation.activatePrimary(workspace.selectedDocument)
        }
        .onChange(of: platform.isNewNoteRequested) { _, requested in
            guard requested else { return }
            platform.isNewNoteRequested = false
            guard workspace.root != nil else {
                platform.requestWorkspacePicker()
                return
            }
            newFolderParentURL = nil
            newNoteTitle = ""
            isCreatingNote = true
        }
        .modifier(
            IPadKeyboardShortcutBridge(
                platform: platform,
                workspace: workspace,
                onCreateHandwritten: {
                    newFolderParentURL = nil
                    newHandwrittenTitle = ""
                    isCreatingHandwritten = true
                }
            )
        )
        .task {
            workspace.onDocumentLocationChanged = { [weak foundation] oldURL, newURL in
                foundation?.migrateDocumentLocation(from: oldURL, to: newURL)
            }
            workspace.restoreLastWorkspaceIfAvailable()
        }
        .background {
            Color.clear
                .fileImporter(
                    isPresented: $platform.isDocumentImporterPresented,
                    allowedContentTypes: [.item],
                    allowsMultipleSelection: false
                ) { result in
                    switch result {
                    case .success(let urls):
                        if let url = urls.first {
                            workspace.importDocument(from: url, inDirectory: newFolderParentURL)
                        }
                    case .failure(let error):
                        workspace.errorMessage = error.localizedDescription
                    }
                }
        }
        .background {
            Color.clear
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
        .alert(String(localized: "New Note"), isPresented: $isCreatingNote) {
            TextField(String(localized: "Note Title"), text: $newNoteTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                newNoteTitle = ""
                newFolderParentURL = nil
            }
            Button(String(localized: "Create")) {
                let title = newNoteTitle
                let parent = newFolderParentURL
                newNoteTitle = ""
                newFolderParentURL = nil
                if let created = workspace.createNewNote(title: title, inDirectory: parent) {
                    foundation.updateSession(document: created) { $0.presentationMode = .edit }
                }
            }
        }
        .alert(String(localized: "New Folder"), isPresented: $isCreatingFolder) {
            TextField(String(localized: "Folder Name"), text: $newFolderTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                newFolderTitle = ""
                newFolderParentURL = nil
            }
            Button(String(localized: "Create")) {
                let name = newFolderTitle
                let parent = newFolderParentURL
                newFolderTitle = ""
                newFolderParentURL = nil
                _ = workspace.createNewFolder(name: name, inDirectory: parent)
            }
        }
        .alert(String(localized: "New Mind Map"), isPresented: $isCreatingMindMap) {
            TextField(String(localized: "Mind Map Title"), text: $newMindMapTitle)
            Button(String(localized: "Cancel"), role: .cancel) {
                newMindMapTitle = ""
                newFolderParentURL = nil
            }
            Button(String(localized: "Create")) {
                let title = newMindMapTitle
                let parent = newFolderParentURL
                newMindMapTitle = ""
                newFolderParentURL = nil
                if let created = workspace.createNewMindMap(title: title, inDirectory: parent) {
                    foundation.updateSession(document: created) { $0.presentationMode = .mindMap }
                }
            }
        }
        .sheet(isPresented: $isCreatingHandwritten) {
            IPadNewHandwrittenSheet(
                initialTitle: newHandwrittenTitle,
                onCreate: { title, mode, preset, orientation, starter in
                    let parent = newFolderParentURL
                    isCreatingHandwritten = false
                    newHandwrittenTitle = ""
                    newFolderParentURL = nil
                    Task {
                        _ = await workspace.createNewHandwrittenNote(
                            title: title,
                            canvasMode: mode,
                            paperPreset: preset,
                            orientation: orientation,
                            starterTemplate: starter,
                            inDirectory: parent
                        )
                    }
                },
                onCancel: {
                    isCreatingHandwritten = false
                    newHandwrittenTitle = ""
                    newFolderParentURL = nil
                }
            )
            .environmentObject(appearance)
            .presentationDetents([.medium])
        }
        .alert(
            String(localized: "Rename"),
            isPresented: Binding(
                get: { renamingDocument != nil },
                set: { if !$0 { renamingDocument = nil } }
            )
        ) {
            TextField(String(localized: "Document Name"), text: $renameDocumentTitle)
            Button(String(localized: "Cancel"), role: .cancel) { renamingDocument = nil }
            Button(String(localized: "Save")) {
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
            Button(String(localized: "Cancel"), role: .cancel) { deletingDocument = nil }
        } message: {
            if let doc = deletingDocument, doc.kind == .folder, !doc.children.isEmpty {
                Text(String(format: String(localized: "Folder \"%@\" contains %d items and will be permanently deleted."), doc.name, doc.children.count))
            } else {
                Text(deletingDocument?.name ?? "")
            }
        }
        .alert(
            String(localized: "Unable to Open Workspace"),
            isPresented: Binding(
                get: { workspace.errorMessage != nil },
                set: { if !$0 { workspace.errorMessage = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) { workspace.errorMessage = nil }
        } message: {
            Text(workspace.errorMessage ?? "")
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


private struct IPadNewHandwrittenSheet: View {
    let initialTitle: String
    let onCreate: (String, LeafspanInkCanvasMode, LeafspanInkPaperPreset, LeafspanInkPageOrientation, LeafspanHandwrittenStarterTemplate) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var title: String
    @State private var canvasMode: LeafspanInkCanvasMode = .paged
    @State private var paperPreset: LeafspanInkPaperPreset = .a4
    @State private var orientation: LeafspanInkPageOrientation = .portrait
    @State private var starterTemplate: LeafspanHandwrittenStarterTemplate = .blank

    init(
        initialTitle: String,
        onCreate: @escaping (String, LeafspanInkCanvasMode, LeafspanInkPaperPreset, LeafspanInkPageOrientation, LeafspanHandwrittenStarterTemplate) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialTitle = initialTitle
        self.onCreate = onCreate
        self.onCancel = onCancel
        _title = State(initialValue: initialTitle)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "Handwritten Note Title"), text: $title)
                }

                Section(String(localized: "Canvas Mode")) {
                    Picker(String(localized: "Canvas Mode"), selection: $canvasMode) {
                        Label(String(localized: "Paged Notebook"), systemImage: "doc.on.doc")
                            .tag(LeafspanInkCanvasMode.paged)
                        Label(String(localized: "Infinite Canvas"), systemImage: "infinity")
                            .tag(LeafspanInkCanvasMode.infinite)
                    }
                    .pickerStyle(.segmented)
                }

                Section(String(localized: "Starter Template")) {
                    Picker(String(localized: "Starter Template"), selection: $starterTemplate) {
                        ForEach(LeafspanHandwrittenStarterTemplate.allCases) { tpl in
                            Text(tpl.localizedTitle).tag(tpl)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if canvasMode == .paged {
                    Section(String(localized: "Paper Size")) {
                        Picker(String(localized: "Paper Size"), selection: $paperPreset) {
                            Text("A4").tag(LeafspanInkPaperPreset.a4)
                            Text("A3").tag(LeafspanInkPaperPreset.a3)
                            Text("B5").tag(LeafspanInkPaperPreset.b5)
                            Text("16:9").tag(LeafspanInkPaperPreset.widescreen16x9)
                        }
                        .pickerStyle(.segmented)

                        Picker(String(localized: "Orientation"), selection: $orientation) {
                            Text(String(localized: "Portrait")).tag(LeafspanInkPageOrientation.portrait)
                            Text(String(localized: "Landscape")).tag(LeafspanInkPageOrientation.landscape)
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            .navigationTitle(String(localized: "New Handwritten Note"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Create")) {
                        onCreate(title, canvasMode, paperPreset, orientation, starterTemplate)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct IPadKeyboardShortcutBridge: ViewModifier {
    @ObservedObject var platform: IPadPlatformServices
    @ObservedObject var workspace: IPadWorkspaceCoordinator
    let onCreateHandwritten: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: platform.isNewHandwrittenRequested) { _, requested in
                guard requested else { return }
                platform.isNewHandwrittenRequested = false
                guard workspace.root != nil else {
                    platform.requestWorkspacePicker()
                    return
                }
                onCreateHandwritten()
            }
            .onChange(of: platform.closeActiveTabTrigger) { _, _ in
                if let current = workspace.selectedDocument {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        workspace.closeTab(current)
                    }
                }
            }
            .onChange(of: platform.switchTabRequest) { _, req in
                guard let req, workspace.openTabs.count >= 2,
                      let current = workspace.selectedDocument,
                      let idx = workspace.openTabs.firstIndex(where: { $0.id == current.id }) else { return }
                let count = workspace.openTabs.count
                let nextIdx = (idx + req.delta + count) % count
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    workspace.selectedDocument = workspace.openTabs[nextIdx]
                }
            }
    }
}
