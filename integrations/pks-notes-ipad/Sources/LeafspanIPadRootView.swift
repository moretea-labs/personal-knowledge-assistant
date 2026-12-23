import LeafspanShared
import StoreKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LeafspanIPadRootView: View {
    var initialDocumentURL: URL? = nil
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases

    private enum RootTextPrompt: Identifiable {
        case newNote(parentURL: URL?)
        case newFolder(parentURL: URL?)
        case newMindMap(parentURL: URL?)
        case rename(LeafspanDocument)

        var id: String {
            switch self {
            case .newNote: "newNote"
            case .newFolder: "newFolder"
            case .newMindMap: "newMindMap"
            case .rename(let doc): "rename-\(doc.id)"
            }
        }

        var title: String {
            switch self {
            case .newNote: String(localized: "New Note")
            case .newFolder: String(localized: "New Folder")
            case .newMindMap: String(localized: "New Mind Map")
            case .rename: String(localized: "Rename")
            }
        }

        var fieldPlaceholder: String {
            switch self {
            case .newNote: String(localized: "Note Title")
            case .newFolder: String(localized: "Folder Name")
            case .newMindMap: String(localized: "Mind Map Title")
            case .rename: String(localized: "Document Name")
            }
        }

        var confirmTitle: String {
            switch self {
            case .newNote, .newFolder, .newMindMap: String(localized: "Create")
            case .rename: String(localized: "Save")
            }
        }
    }

    @State private var activeTextPrompt: RootTextPrompt?
    @State private var textPromptInput = ""
    @State private var isCreatingHandwritten = false
    @State private var newHandwrittenTitle = ""
    @State private var newFolderParentURL: URL?
    @State private var showsAppearancePopover = false
    @State private var showingProPaywall = false
    @State private var deletingDocument: LeafspanDocument?
    @State private var pendingInitialDocumentURL: URL?
    @State private var hasSeenActiveScene = false
    @State private var reviewPromptTask: Task<Void, Never>?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview

    private var isAnyAppModalPresented: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .compactMap(\.rootViewController)
            .contains { Self.containsPresentedController($0) }
    }

    private static func containsPresentedController(_ controller: UIViewController) -> Bool {
        controller.presentedViewController != nil
            || controller.children.contains(where: Self.containsPresentedController)
    }

    private var reviewPresentationReadiness: AppReviewPromptPolicy.PresentationReadiness {
        AppReviewPromptPolicy.PresentationReadiness(
            hasCompletedInitialLaunch: hasSeenActiveScene,
            isActiveScene: scenePhase == .active,
            hasLoadedWorkspace: workspace.root != nil,
            isLoading: workspace.isLoadingWorkspace || workspace.isRestoringWorkspace,
            hasError: workspace.errorMessage != nil,
            isEditingOrTyping: workspace.selectedDocument != nil,
            hasPendingMutations: workspace.isSearching,
            isPresentingAnotherFlow: activeTextPrompt != nil
                || isCreatingHandwritten
                || showsAppearancePopover
                || showingProPaywall
                || platform.isSettingsPresented
                || platform.isQuickOpenPresented
                || platform.isDocumentImporterPresented
                || platform.isWorkspacePickerPresented
                || platform.shareRequest != nil
                || deletingDocument != nil
                || isAnyAppModalPresented
        )
    }

    private func scheduleReviewConsideration() {
        reviewPromptTask?.cancel()
        reviewPromptTask = Task { @MainActor in
            await considerReviewAtNaturalPause()
        }
    }

    private func considerReviewAtNaturalPause() async {
        guard AppReviewPromptPolicy.shared.canRequestNow(when: reviewPresentationReadiness) else {
            return
        }

        do {
            try await Task.sleep(for: .seconds(2))
        } catch {
            return
        }

        guard !Task.isCancelled,
              AppReviewPromptPolicy.shared.claimRequestIfEligible(
                  when: reviewPresentationReadiness
              ) else {
            return
        }

        requestReview()
    }

        var body: some View {
            contentStack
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

        private var contentStack: some View {
            ZStack {
            if workspace.root == nil && workspace.isRestoringWorkspace {
                IPadWorkspaceRestoringView()
                    .transition(.opacity)
            } else if workspace.root == nil {
                NavigationStack {
                    IPadWelcomeStudioView(
                        onOpenWorkspace: { platform.requestWorkspacePicker() }
                    )
                    .toolbar {
                        if horizontalSizeClass != .compact {
                            ToolbarItem(placement: .topBarTrailing) {
                                appearanceToolbarButton
                            }
                        }
                    }
                }
                .transition(.opacity)
            } else if let activeDocument = workspace.selectedDocument {
                // Level 2: Dedicated full-screen Document Studio (Reader / Editor / PDF / Handwritten / Mind Map)
                // Keep the NavigationStack & IPadDocumentHost identity stable across open-tab switches
                // so switching documents never tears down the chrome or flashes a slide transition.
                NavigationStack {
                    IPadDocumentHost(
                        document: activeDocument,
                        workspaceRoot: workspace.root,
                        onBackToLibrary: {
                            workspace.selectedDocument = nil
                        }
                    )
                }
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
                        if let created = workspace.createNewNote(inDirectory: parentURL) {
                            foundation.updateSession(document: created) { $0.presentationMode = .edit }
                        }
                    },
                    onCreateHandwritten: { parentURL in
                        Task {
                            _ = await workspace.createNewHandwrittenNote(
                                title: "",
                                inDirectory: parentURL
                            )
                        }
                    },
                    onCreateMindMap: { parentURL in
                        guard purchases.allows(.mindMap) else {
                            showingProPaywall = true
                            return
                        }
                        textPromptInput = ""
                        activeTextPrompt = .newMindMap(parentURL: parentURL)
                    },
                    onCreateFolder: { parentURL in
                        textPromptInput = ""
                        activeTextPrompt = .newFolder(parentURL: parentURL)
                    },
                    onCreateStarterGuide: { parentURL in
                        Task {
                            _ = await workspace.createStarterGuide(inDirectory: parentURL)
                        }
                    },
                    onImportFile: { parentURL in
                        newFolderParentURL = parentURL
                        platform.requestDocumentImporter()
                    },
                    onRenameDocument: { doc in
                        textPromptInput = doc.name
                        activeTextPrompt = .rename(doc)
                    },
                    onDeleteDocument: { doc in
                        deletingDocument = doc
                    },
                    onShowProPaywall: {
                        showingProPaywall = true
                    }
                )
                .transition(.opacity)
            }
        }
        .preferredColorScheme(appearance.preferredColorScheme)
        .sheet(isPresented: $showingProPaywall) {
            IPadProPaywallView()
                .environmentObject(purchases)
                .environmentObject(appearance)
        }
        .sheet(isPresented: $platform.isSettingsPresented) {
            IPadSettingsView()
                .environmentObject(appearance)
                .environmentObject(workspace)
                .environmentObject(platform)
                .environmentObject(purchases)
                .preferredColorScheme(appearance.preferredColorScheme)
        }
        .background(appearance.theme.canvas.ignoresSafeArea())
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: workspace.selectedDocument != nil)
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: workspace.root == nil)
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
            if let pendingURL = pendingInitialDocumentURL,
               let matched = workspace.document(at: pendingURL) {
                workspace.selectedDocument = matched
                pendingInitialDocumentURL = nil
            }
        }
        .onAppear {
            if let initialDocumentURL {
                if let matched = workspace.document(at: initialDocumentURL) {
                    workspace.selectedDocument = matched
                } else {
                    pendingInitialDocumentURL = initialDocumentURL
                }
            }
        }
        .onChange(of: workspace.selectedDocument?.id) { _, _ in
            foundation.activatePrimary(workspace.selectedDocument)
            if workspace.selectedDocument == nil {
                if hasSeenActiveScene {
                    scheduleReviewConsideration()
                }
            } else {
                reviewPromptTask?.cancel()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                if hasSeenActiveScene {
                    scheduleReviewConsideration()
                } else {
                    hasSeenActiveScene = true
                }
            } else {
                reviewPromptTask?.cancel()
            }
        }
        .onDisappear {
            reviewPromptTask?.cancel()
        }
        .onChange(of: platform.isAppearanceRequested) { _, requested in
            guard requested else { return }
            platform.isAppearanceRequested = false
            showsAppearancePopover = true
        }
        .onChange(of: platform.shareCurrentDocumentTrigger) { _, _ in
            if let url = workspace.selectedDocument?.url {
                platform.share(url: url)
            }
        }
        .userActivity("com.greyson.leafspan.viewDocument", element: workspace.selectedDocument?.url) { url, activity in
            activity.title = url.deletingPathExtension().lastPathComponent
            activity.isEligibleForHandoff = true
            activity.userInfo = [
                "fileName": url.lastPathComponent,
                "path": url.standardizedFileURL.path
            ]
        }
        .onContinueUserActivity("com.greyson.leafspan.viewDocument") { activity in
            guard let fileName = activity.userInfo?["fileName"] as? String else { return }
            if let match = workspace.flattenedOpenableDocuments.first(where: {
                $0.url.lastPathComponent.caseInsensitiveCompare(fileName) == .orderedSame
            }) {
                workspace.selectDocument(at: match.url)
            }
        }
        .modifier(IPadDeepLinkBridgeModifier(platform: platform, workspace: workspace))
        .onChange(of: platform.isNewNoteRequested) { _, requested in
            guard requested else { return }
            platform.isNewNoteRequested = false
            guard workspace.root != nil else {
                platform.requestWorkspacePicker()
                return
            }
            if let created = workspace.createNewNote(inDirectory: nil) {
                foundation.updateSession(document: created) { $0.presentationMode = .edit }
            }
        }
        .modifier(
            IPadKeyboardShortcutBridge(
                platform: platform,
                workspace: workspace,
                foundation: foundation,
                onCreateHandwritten: {
                    newFolderParentURL = nil
                    newHandwrittenTitle = ""
                    isCreatingHandwritten = true
                }
            )
        )
        .task { [foundation] in
            workspace.onDocumentLocationChanged = { [weak foundation] oldURL, newURL in
                foundation?.migrateDocumentLocation(from: oldURL, to: newURL)
            }
            let args = ProcessInfo.processInfo.arguments
            if let flagIndex = args.firstIndex(of: "-LEAFSPAN_UITEST_WORKSPACE"),
               args.indices.contains(flagIndex + 1) {
                let testPath = args[flagIndex + 1]
                let testRoot = URL(fileURLWithPath: testPath, isDirectory: true)
                workspace.openWorkspaceForUITest(testRoot)
                if let mmIndex = args.firstIndex(of: "-LEAFSPAN_UITEST_MINDMAP_FILE"),
                   args.indices.contains(mmIndex + 1) {
                    let mmURL = testRoot.appendingPathComponent(args[mmIndex + 1])
                    let mmDoc = LeafspanDocument(url: mmURL, kind: .markdown)
                    foundation.updateSession(document: mmDoc) { $0.presentationMode = .mindMap }
                }
            } else {
                workspace.restoreLastWorkspaceIfAvailable()
            }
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
        .sheet(item: $activeTextPrompt) { prompt in
            IPadTextPromptSheet(
                title: prompt.title,
                placeholder: prompt.fieldPlaceholder,
                confirmTitle: prompt.confirmTitle,
                initialValue: textPromptInput,
                onConfirm: { value in
                    textPromptInput = ""
                    activeTextPrompt = nil
                    switch prompt {
                    case .newNote(let parentURL):
                        Task { @MainActor in
                            await Task.yield()
                            if let created = workspace.createNewNote(title: value, inDirectory: parentURL) {
                                foundation.updateSession(document: created) { $0.presentationMode = .edit }
                            }
                        }
                    case .newFolder(let parentURL):
                        _ = workspace.createNewFolder(name: value, inDirectory: parentURL)
                    case .newMindMap(let parentURL):
                        Task { @MainActor in
                            await Task.yield()
                            if let created = workspace.createNewMindMap(title: value, inDirectory: parentURL) {
                                foundation.updateSession(document: created) { $0.presentationMode = .mindMap }
                            }
                        }
                    case .rename(let doc):
                        workspace.renameDocument(doc, to: value)
                    }
                },
                onCancel: {
                    textPromptInput = ""
                    activeTextPrompt = nil
                }
            )
            .environmentObject(appearance)
            .presentationDetents([.medium])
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
                .environmentObject(platform)
        }
    }
}

private struct IPadTextPromptSheet: View {
    let title: String
    let placeholder: String
    let confirmTitle: String
    let onConfirm: (String) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var text: String

    init(
        title: String,
        placeholder: String,
        confirmTitle: String,
        initialValue: String,
        onConfirm: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.placeholder = placeholder
        self.confirmTitle = confirmTitle
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _text = State(initialValue: initialValue)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(placeholder, text: $text)
                        .accessibilityIdentifier("leafspan.prompt.textField")
                        .submitLabel(.done)
                        .onSubmit { onConfirm(text) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(appearance.theme.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) { onConfirm(text) }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("leafspan.prompt.confirm")
                }
            }
        }
    }
}

private struct IPadWorkspaceRestoringView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(appearance.theme.accent)
            ProgressView()
                .controlSize(.regular)
                .tint(appearance.theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.theme.canvas.ignoresSafeArea())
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
                        .accessibilityIdentifier("leafspan.prompt.textField")
                        .submitLabel(.done)
                        .onSubmit {
                            onCreate(title, canvasMode, paperPreset, orientation, starterTemplate)
                        }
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
                    .accessibilityIdentifier("leafspan.prompt.confirm")
                }
            }
        }
    }
}

private struct IPadKeyboardShortcutBridge: ViewModifier {
    @ObservedObject var platform: IPadPlatformServices
    @ObservedObject var workspace: IPadWorkspaceCoordinator
    @ObservedObject var foundation: IPadWorkspaceFoundationState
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
                        if foundation.interaction.companionDocumentID == current.id {
                            foundation.activateCompanion(nil)
                        }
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

private struct IPadDeepLinkBridgeModifier: ViewModifier {
    @ObservedObject var platform: IPadPlatformServices
    @ObservedObject var workspace: IPadWorkspaceCoordinator

    private func consumePendingDeepLinkIfReady() {
        guard let action = platform.pendingDeepLinkAction, let root = workspace.root else { return }
        switch action {
        case .openDocument(let relativePath):
            let target = root.appendingPathComponent(relativePath)
            if let doc = workspace.document(at: target) {
                workspace.selectedDocument = doc
                platform.pendingDeepLinkAction = nil
            } else if workspace.libraryRevision > 0 && !workspace.isLoadingWorkspace {
                platform.pendingDeepLinkAction = nil
            }
        case .quickCapture, .voiceCapture, .shortNotes:
            if workspace.selectedDocument != nil {
                workspace.selectedDocument = nil
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .task {
                consumePendingDeepLinkIfReady()
            }
            .onChange(of: platform.pendingDeepLinkAction) { _, _ in
                consumePendingDeepLinkIfReady()
            }
            .onChange(of: workspace.root) { _, _ in
                consumePendingDeepLinkIfReady()
            }
            .onChange(of: workspace.libraryRevision) { _, _ in
                consumePendingDeepLinkIfReady()
            }
    }
}
