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
            newNoteTitle = ""
            isCreatingNote = true
        }
        .task {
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
                            workspace.importDocument(from: url)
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
            Button(String(localized: "Cancel"), role: .cancel) { newNoteTitle = "" }
            Button(String(localized: "Create")) {
                let title = newNoteTitle
                newNoteTitle = ""
                if let created = workspace.createNewNote(title: title) {
                    foundation.updateSession(document: created) { $0.presentationMode = .edit }
                }
            }
        }
        .alert(String(localized: "New Mind Map"), isPresented: $isCreatingMindMap) {
            TextField(String(localized: "Mind Map Title"), text: $newMindMapTitle)
            Button(String(localized: "Cancel"), role: .cancel) { newMindMapTitle = "" }
            Button(String(localized: "Create")) {
                let title = newMindMapTitle
                newMindMapTitle = ""
                if let created = workspace.createNewMindMap(title: title) {
                    foundation.updateSession(document: created) { $0.presentationMode = .mindMap }
                }
            }
        }
        .alert(String(localized: "New Handwritten Note"), isPresented: $isCreatingHandwritten) {
            TextField(String(localized: "Handwritten Note Title"), text: $newHandwrittenTitle)
            Button(String(localized: "Cancel"), role: .cancel) { newHandwrittenTitle = "" }
            Button(String(localized: "Create")) {
                let title = newHandwrittenTitle
                newHandwrittenTitle = ""
                Task { _ = await workspace.createNewHandwrittenNote(title: title) }
            }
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
            Text(deletingDocument?.name ?? "")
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
