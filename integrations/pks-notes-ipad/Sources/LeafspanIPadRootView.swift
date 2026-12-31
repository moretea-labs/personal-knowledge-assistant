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
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @Environment(\.locale) private var locale

    private enum RootTextPrompt: Identifiable {
        case newNote(parentURL: URL?, expectedRoot: URL?)
        case newFolder(parentURL: URL?, expectedRoot: URL?)
        case newMindMap(parentURL: URL?, expectedRoot: URL?)
        case rename(IPadRootModalActionPolicy.AuthorizedDocumentRequest)

        var id: String {
            switch self {
            case .newNote: "newNote"
            case .newFolder: "newFolder"
            case .newMindMap: "newMindMap"
            case .rename(let request): "rename-\(request.document.id)"
            }
        }

        var expectedRoot: URL? {
            switch self {
            case .newNote(_, let root),
                 .newFolder(_, let root),
                 .newMindMap(_, let root):
                return root
            case .rename(let request):
                return request.expectedRoot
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

        func canConfirm(_ raw: String) -> Bool {
            switch self {
            case .rename(let request):
                return IPadRootPromptValidation.canConfirmRename(raw, document: request.document)
            case .newNote, .newFolder, .newMindMap:
                return true
            }
        }
    }

    @State private var activeTextPrompt: RootTextPrompt?
    @State private var textPromptInput = ""
    @State private var isCreatingHandwritten = false
    @State private var newHandwrittenTitle = ""
    @State private var handwrittenContext: IPadRootModalActionPolicy.ScopedDirectoryRequest?
    @State private var importContext: IPadRootModalActionPolicy.ScopedDirectoryRequest?
    @State private var showsAppearancePopover = false
    @State private var showingProPaywall = false
    @State private var proPaywallFeature: LeafspanProFeature?
    @State private var deletingRequest: IPadRootModalActionPolicy.DeleteConfirmationRequest?
    @State private var pendingQuickOpenFollowUp: IPadQuickOpenFollowUp?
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
                || deletingRequest != nil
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
        withRootSheetsAndDialogs(
            withRootImporters(
                withRootShortcutsAndLifecycle(
                    withRootObservers(stageBody)
                )
            )
        )
    }

    private var stageBody: some View {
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
                libraryHubStage
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(appearance.preferredColorScheme)
        .background(appearance.theme.canvas.ignoresSafeArea())
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: workspace.selectedDocument != nil)
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: workspace.root == nil)
    }

    private var libraryHubStage: some View {
        IPadLibraryHubView(
            onOpenDocument: { doc in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    workspace.selectedDocument = doc
                }
            },
            onCreateNote: { parentURL in
                guard !appLock.isLocked, workspace.root != nil else { return }
                if let created = workspace.createNewNote(inDirectory: parentURL) {
                    foundation.updateSession(document: created) { $0.presentationMode = .edit }
                }
            },
            onCreateHandwritten: { parentURL in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                Task {
                    await IPadRootModalActionPolicy.performAsyncCreateHandwritten(
                        title: "",
                        canvasMode: .paged,
                        paperPreset: .a4,
                        orientation: .portrait,
                        starterTemplate: .blank,
                        parentURL: parentURL,
                        expectedRoot: expectedRoot,
                        workspace: workspace,
                        appLock: appLock
                    )
                }
            },
            onCreateMindMap: { parentURL in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                guard purchases.allows(.mindMap) else { proPaywallFeature = .mindMap; showingProPaywall = true; return }
                textPromptInput = ""
                activeTextPrompt = .newMindMap(parentURL: parentURL, expectedRoot: expectedRoot)
            },
            onCreateFolder: { parentURL in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                textPromptInput = ""
                activeTextPrompt = .newFolder(parentURL: parentURL, expectedRoot: expectedRoot)
            },
            onCreateStarterGuide: { parentURL in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                let selectedLanguage = LeafspanStudyLanguage.resolve(locale: locale)
                Task {
                    guard LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot), !appLock.isLocked else { return }
                    _ = await workspace.createStarterGuide(inDirectory: parentURL, language: selectedLanguage)
                }
            },
            onImportFile: { parentURL in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                importContext = .init(parentURL: parentURL, expectedRoot: expectedRoot)
                platform.requestDocumentImporter()
            },
            onRenameDocument: { doc in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                let wasProtected = !appLock.protectedDocumentURLs(in: [doc]).isEmpty
                appLock.performAfterUnlock(
                    forDocuments: [doc],
                    batchReason: String(localized: "Unlock Leafspan to view your notes."),
                    onDenied: { errorMessage in
                        if let errorMessage, !errorMessage.isEmpty {
                            workspace.errorMessage = errorMessage
                        }
                    }
                ) {
                    let request = IPadRootModalActionPolicy.AuthorizedDocumentRequest(
                        document: doc,
                        expectedRoot: expectedRoot,
                        authorizedEpoch: appLock.protectionEpoch,
                        wasOneShotAuthorized: wasProtected
                    )
                    guard IPadRootModalActionPolicy.canCommitAuthorizedDocumentAction(
                        request,
                        currentRoot: workspace.root,
                        isAppLocked: appLock.isLocked,
                        currentProtectionEpoch: appLock.protectionEpoch,
                        protectedDocumentURLs: appLock.protectedDocumentURLs(in: [doc])
                    ) else { return }
                    textPromptInput = doc.name
                    activeTextPrompt = .rename(request)
                }
            },
            onDeleteDocument: { doc in
                guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                deletingRequest = .init(document: doc, expectedRoot: expectedRoot)
            },
            onShowProPaywall: { proPaywallFeature = nil; showingProPaywall = true }
        )
    }

    private func withRootObservers<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
                resetTransientModals(clearWorkspaceOverlays: true)
                syncFoundationWorkspaceBinding(clearPrimaryIfMissingRoot: true)
            }
            .onChange(of: appLock.isLocked) { _, isLocked in
                if isLocked {
                    resetTransientModals(clearWorkspaceOverlays: true)
                    platform.isQuickOpenPresented = false
                    platform.isSettingsPresented = false
                    platform.isDocumentImporterPresented = false
                    platform.isWorkspacePickerPresented = false
                }
            }
            .onChange(of: appLock.contentProtectedNotePaths) { _, _ in
                dismissStaleRenamePromptIfNeeded()
            }
            .onChange(of: appLock.protectionEpoch) { _, _ in
                dismissStaleRenamePromptIfNeeded()
            }
            .onChange(of: workspace.documents) { _, _ in
                syncFoundationWorkspaceBinding(clearPrimaryIfMissingRoot: false)
                if let pendingURL = pendingInitialDocumentURL,
                   let matched = workspace.document(at: pendingURL) {
                    workspace.selectedDocument = matched
                    pendingInitialDocumentURL = nil
                }
            }
            .onChange(of: workspace.hasCompletedFullScan) { _, completed in
                if completed {
                    syncFoundationWorkspaceBinding(clearPrimaryIfMissingRoot: false)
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
    }

    private func withRootShortcutsAndLifecycle<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: platform.isAppearanceRequested) { _, requested in
                guard requested else { return }
                platform.isAppearanceRequested = false
                showsAppearancePopover = true
            }
            .onChange(of: platform.shareCurrentDocumentTrigger) { _, _ in
                if let doc = workspace.selectedDocument {
                    IPadLockedNotePrivacyPolicy.performProtectedShare(
                        for: doc,
                        workspace: workspace,
                        appLock: appLock
                    ) { url in
                        platform.share(url: url)
                    }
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
                guard !appLock.isLocked else { return }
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
                    isAppLocked: appLock.isLocked,
                    onCreateHandwritten: {
                        guard !appLock.isLocked, let expectedRoot = workspace.root?.standardizedFileURL else { return }
                        handwrittenContext = .init(parentURL: nil, expectedRoot: expectedRoot)
                        newHandwrittenTitle = ""
                        isCreatingHandwritten = true
                    }
                )
            )
            .task { [foundation, appLock] in
                configureWorkspaceCallbacksAndRestore(foundation: foundation, appLock: appLock)
            }
    }

    private func withRootImporters<Content: View>(_ content: Content) -> some View {
        content
            .background {
                Color.clear
                    .fileImporter(
                        isPresented: $platform.isDocumentImporterPresented,
                        allowedContentTypes: [.item],
                        allowsMultipleSelection: false
                    ) { result in
                        let context = importContext
                        importContext = nil
                        guard IPadRootModalActionPolicy.isActionPermitted(
                            expectedRoot: context?.expectedRoot ?? workspace.root?.standardizedFileURL,
                            currentRoot: workspace.root,
                            isAppLocked: appLock.isLocked
                        ) else {
                            return
                        }
                        switch result {
                        case .success(let urls):
                            if let url = urls.first {
                                workspace.importDocument(from: url, inDirectory: context?.parentURL)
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
    }

    private func withRootSheetsAndDialogs<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $showingProPaywall, onDismiss: { proPaywallFeature = nil }) {
                IPadProPaywallView(highlightedFeature: proPaywallFeature)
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
            .sheet(item: $platform.shareRequest) { request in
                IPadActivityView(items: request.items)
            }
            .onChange(of: platform.isQuickOpenPresented) { _, isPresented in
                if isPresented { pendingQuickOpenFollowUp = nil }
            }
            .sheet(isPresented: $platform.isQuickOpenPresented, onDismiss: handleQuickOpenDismiss) {
                quickOpenSheetContent
            }
            .sheet(item: $activeTextPrompt) { prompt in
                IPadTextPromptSheet(
                    title: prompt.title,
                    placeholder: prompt.fieldPlaceholder,
                    confirmTitle: prompt.confirmTitle,
                    initialValue: textPromptInput,
                    validateInput: { prompt.canConfirm($0) },
                    onConfirm: { value in
                        confirmTextPrompt(prompt, value: value)
                    },
                    onCancel: {
                        textPromptInput = ""
                        activeTextPrompt = nil
                    }
                )
                .environmentObject(appearance)
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $isCreatingHandwritten) {
                IPadNewHandwrittenSheet(
                    initialTitle: newHandwrittenTitle,
                    onCreate: { title, mode, preset, orientation, starter in
                        let context = handwrittenContext
                        isCreatingHandwritten = false
                        newHandwrittenTitle = ""
                        handwrittenContext = nil
                        Task {
                            await IPadRootModalActionPolicy.performAsyncCreateHandwritten(
                                title: title,
                                canvasMode: mode,
                                paperPreset: preset,
                                orientation: orientation,
                                starterTemplate: starter,
                                parentURL: context?.parentURL,
                                expectedRoot: context?.expectedRoot,
                                workspace: workspace,
                                appLock: appLock
                            )
                        }
                    },
                    onCancel: {
                        isCreatingHandwritten = false
                        newHandwrittenTitle = ""
                        handwrittenContext = nil
                    }
                )
                .environmentObject(appearance)
                .presentationDetents([.medium, .large])
            }
            .confirmationDialog(
                String(localized: "Delete Document?"),
                isPresented: isDeleteDialogPresented,
                titleVisibility: .visible,
                actions: deleteDialogActions,
                message: deleteDialogMessage
            )
    }

    private func configureWorkspaceCallbacksAndRestore(
        foundation: IPadWorkspaceFoundationState,
        appLock: IPadAppLockController
    ) {
        workspace.onDocumentLocationChanged = { [weak foundation] oldURL, newURL in
            foundation?.migrateDocumentLocation(from: oldURL, to: newURL)
        }
        workspace.onLockedDocumentsRestored = { [weak appLock] urls in
            appLock?.restoreLocks(at: urls)
        }
        workspace.contentProtectedNotePathsProvider = { [weak appLock] in
            appLock?.contentProtectedNotePaths ?? []
        }
        workspace.lockedNotePathsProvider = { [weak appLock] in
            appLock?.lockedNotePaths ?? []
        }
        workspace.isAppLockEnabledProvider = { [weak appLock] in
            appLock?.isEnabled ?? false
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

    private var isDeleteDialogPresented: Binding<Bool> {
        Binding(
            get: { deletingRequest != nil },
            set: { if !$0 { deletingRequest = nil } }
        )
    }

    @ViewBuilder
    private func deleteDialogActions() -> some View {
        Button(String(localized: "Move to Trash"), role: .destructive) {
            if let request = deletingRequest {
                deletingRequest = nil
                IPadRootModalActionPolicy.performProtectedDelete(
                    request: request,
                    workspace: workspace,
                    appLock: appLock
                )
            }
        }
        Button(String(localized: "Cancel"), role: .cancel) { deletingRequest = nil }
    }

    @ViewBuilder
    private func deleteDialogMessage() -> some View {
        if let doc = deletingRequest?.document, doc.kind == .folder, !doc.children.isEmpty {
            Text(String(format: String(localized: "Folder \"%@\" contains %d items and will be moved to Recently Deleted."), doc.name, doc.children.count))
        } else {
            Text(deletingRequest?.document.name ?? "")
        }
    }

    private func resetTransientModals(clearWorkspaceOverlays: Bool) {
        activeTextPrompt = nil
        textPromptInput = ""
        isCreatingHandwritten = false
        newHandwrittenTitle = ""
        handwrittenContext = nil
        importContext = nil
        deletingRequest = nil
        pendingQuickOpenFollowUp = nil
        if clearWorkspaceOverlays {
            showsAppearancePopover = false
            showingProPaywall = false
            proPaywallFeature = nil
        }
    }

    private func confirmTextPrompt(_ prompt: RootTextPrompt, value: String) {
        textPromptInput = ""
        activeTextPrompt = nil
        guard IPadRootModalActionPolicy.isActionPermitted(
            expectedRoot: prompt.expectedRoot,
            currentRoot: workspace.root,
            isAppLocked: appLock.isLocked
        ) else {
            return
        }
        switch prompt {
        case .newNote(let parentURL, let expectedRoot):
            Task { @MainActor in
                await IPadRootModalActionPolicy.performAsyncCreateNote(
                    title: value,
                    parentURL: parentURL,
                    expectedRoot: expectedRoot,
                    workspace: workspace,
                    foundation: foundation,
                    appLock: appLock
                )
            }
        case .newFolder(let parentURL, _):
            _ = workspace.createNewFolder(name: value, inDirectory: parentURL)
        case .newMindMap(let parentURL, let expectedRoot):
            Task { @MainActor in
                await IPadRootModalActionPolicy.performAsyncCreateMindMap(
                    title: value,
                    parentURL: parentURL,
                    expectedRoot: expectedRoot,
                    workspace: workspace,
                    foundation: foundation,
                    appLock: appLock
                )
            }
        case .rename(let request):
            IPadRootModalActionPolicy.performProtectedRename(
                request: request,
                newName: value,
                workspace: workspace,
                appLock: appLock
            )
        }
    }

    private func dismissStaleRenamePromptIfNeeded() {
        if case .rename(let request) = activeTextPrompt,
           IPadRootModalActionPolicy.shouldDismissAuthorizedDocumentModal(
               request,
               currentRoot: workspace.root,
               isAppLocked: appLock.isLocked,
               currentProtectionEpoch: appLock.protectionEpoch,
               protectedDocumentURLs: appLock.protectedDocumentURLs(in: [request.document])
           ) {
            activeTextPrompt = nil
            textPromptInput = ""
        }
    }

    private var quickOpenSheetContent: some View {
        IPadQuickOpenSheet(onRequestSplitView: handleQuickOpenSplitRequest)
            .environmentObject(workspace)
            .environmentObject(foundation)
            .environmentObject(appearance)
            .environmentObject(appLock)
            .presentationDetents([.medium, .large])
    }

    private func handleQuickOpenSplitRequest(_ target: LeafspanDocument) {
        guard IPadLockedNotePrivacyPolicy.canOpenCompanion(
            targetURL: target.url,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        ) else {
            return
        }
        let plan = IPadQuickOpenFollowUpPolicy.planRequest(
            .openSplit(target),
            isCompact: horizontalSizeClass == .compact
        )
        pendingQuickOpenFollowUp = plan.pendingFollowUp
        if plan.shouldDismissSheet {
            platform.isQuickOpenPresented = false
        }
        if case .openSplit(let immediate) = plan.immediateFollowUp,
           IPadLockedNotePrivacyPolicy.canOpenCompanion(
               targetURL: immediate.url,
               isAppLocked: appLock.isLocked,
               protectedPaths: appLock.contentProtectedNotePaths
           ) {
            foundation.activateCompanion(immediate)
        }
    }

    private func handleQuickOpenDismiss() {
        if case .openSplit(let target) = IPadQuickOpenFollowUpPolicy.consumePending(&pendingQuickOpenFollowUp),
           IPadLockedNotePrivacyPolicy.canOpenCompanion(
               targetURL: target.url,
               isAppLocked: appLock.isLocked,
               protectedPaths: appLock.contentProtectedNotePaths
           ) {
            foundation.activateCompanion(target)
        }
    }

    private func syncFoundationWorkspaceBinding(clearPrimaryIfMissingRoot: Bool) {
        guard let root = workspace.root else {
            if clearPrimaryIfMissingRoot {
                foundation.bindWorkspace(root: nil, documents: [])
                foundation.activatePrimary(nil)
            }
            return
        }
        foundation.bindWorkspace(
            root: root,
            documents: workspace.documents,
            isFullScanComplete: workspace.hasCompletedFullScan
        )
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
