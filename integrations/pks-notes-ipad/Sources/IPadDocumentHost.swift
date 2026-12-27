import LeafspanShared
import PDFKit
import SwiftUI

struct IPadDocumentHost: View {
    let document: LeafspanDocument?
    let workspaceRoot: URL?
    var onBackToLibrary: (() -> Void)? = nil
    var onStudyModeChange: ((Bool) -> Void)? = nil

    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusedValue(\.leafspanDocumentCommands) private var documentCommands

    @State private var showsAppearancePopover = false
    @State private var showsDocumentSwitcher = false
    @State private var isChoosingCompanion = false
    @State private var showingProPaywall = false
    @State private var showsMarkdownExportSheet = false
    @State private var activeCompanionPane: IPadCompanionPane = .primary
    @State private var isPDFStudyNoteActive = false
    @State private var isCompactChromeVisible = false
    @State private var pendingSwitcherFollowUp: IPadDocumentSwitcherFollowUp?
    @State private var pendingCompanionPickerFollowUp: IPadDocumentHostModalFollowUp?
    @State private var pendingInspectorFollowUp: IPadDocumentHostModalFollowUp?
    @State private var popoverFollowUpTask: Task<Void, Never>?

    private var companionDocument: LeafspanDocument? {
        guard let companionID = foundation.interaction.companionDocumentID,
              companionID != document?.id else { return nil }
        return workspace.document(withID: companionID)
    }

    private var inspectedDocument: LeafspanDocument? {
        if let activeID = foundation.interaction.activeDocumentID,
           let matched = workspace.document(withID: activeID) {
            return matched
        }
        return document
    }

    private var eligibleCompanionDocuments: [LeafspanDocument] {
        workspace.flattenedOpenableDocuments.filter { $0.id != document?.id }
    }

    private var hidesCompactPDFChrome: Bool {
        IPadDocumentHostChromePolicy.shouldHideCompactPDFChrome(
            isCompact: horizontalSizeClass == .compact,
            documentKind: document?.kind,
            isCompactChromeVisible: isCompactChromeVisible,
            isPDFStudyNoteActive: isPDFStudyNoteActive,
            isSplit: foundation.isSplit
        )
    }

    var body: some View {
        withInspectorAndPaywallSheets(withCompanionAndAppearanceSheets(withStateObservers(stageContent)))
            .toolbar {
                documentToolbarContent
            }
    }

    @ViewBuilder
    private var primaryStageBody: some View {
        if let document,
           let companionDocument,
           foundation.isSplit,
           !(document.kind == .pdf && isPDFStudyNoteActive) {
            IPadCompanionHost(
                activePane: $activeCompanionPane,
                primaryTitle: document.name,
                companionTitle: companionDocument.name,
                onSwapPanes: {
                    swapPrimaryAndCompanion(current: document, companion: companionDocument)
                },
                onCloseCompanion: {
                    foundation.activateCompanion(nil)
                }
            ) {
                LeafspanDocumentDetail(
                    document: document,
                    workspaceRoot: workspaceRoot,
                    initialPresentationMode: currentPresentationMode(for: document),
                    onPresentationModeChange: { updatePresentationMode($0, for: document) },
                    pendingMarkdownAnchor: foundation.pendingMarkdownAnchor(for: document),
                    onConsumeMarkdownAnchor: { token in
                        foundation.consumeMarkdownAnchor(token: token, for: document)
                    },
                    initialPDFPage: foundation.session(for: document).viewport.page,
                    pendingPDFNavigation: foundation.pendingPDFNavigation(for: document),
                    onConsumePDFNavigation: { token in
                        foundation.consumePDFNavigation(token: token, for: document)
                    },
                    onPDFPageChange: { page in
                        foundation.updateSession(document: document) { $0.viewport.page = page }
                    },
                    onStudyModeChange: { active in
                        isPDFStudyNoteActive = active
                        onStudyModeChange?(active)
                    },
                    isActive: foundation.interaction.focusedPane == .primary,
                    onActivate: { foundation.focusPane(.primary) }
                )
                .id(document.id)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    foundation.focusPane(.primary)
                })
            } companion: {
                LeafspanDocumentDetail(
                    document: companionDocument,
                    workspaceRoot: workspaceRoot,
                    initialPresentationMode: currentPresentationMode(for: companionDocument),
                    onPresentationModeChange: { updatePresentationMode($0, for: companionDocument) },
                    pendingMarkdownAnchor: foundation.pendingMarkdownAnchor(for: companionDocument),
                    onConsumeMarkdownAnchor: { token in
                        foundation.consumeMarkdownAnchor(token: token, for: companionDocument)
                    },
                    initialPDFPage: foundation.session(for: companionDocument).viewport.page,
                    pendingPDFNavigation: foundation.pendingPDFNavigation(for: companionDocument),
                    onConsumePDFNavigation: { token in
                        foundation.consumePDFNavigation(token: token, for: companionDocument)
                    },
                    onPDFPageChange: { page in
                        foundation.updateSession(document: companionDocument) { $0.viewport.page = page }
                    },
                    onStudyModeChange: nil,
                    isActive: foundation.interaction.focusedPane == .companion,
                    onActivate: { foundation.focusPane(.companion) }
                )
                .id(companionDocument.id)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    foundation.focusPane(.companion)
                })
            }
        } else {
            LeafspanDocumentDetail(
                document: document,
                workspaceRoot: workspaceRoot,
                initialPresentationMode: document.flatMap { currentPresentationMode(for: $0) },
                onPresentationModeChange: { mode in
                    if let document { updatePresentationMode(mode, for: document) }
                },
                pendingMarkdownAnchor: document.flatMap { foundation.pendingMarkdownAnchor(for: $0) },
                onConsumeMarkdownAnchor: { token in
                    if let document {
                        foundation.consumeMarkdownAnchor(token: token, for: document)
                    }
                },
                initialPDFPage: document.flatMap { foundation.session(for: $0).viewport.page },
                pendingPDFNavigation: document.flatMap { foundation.pendingPDFNavigation(for: $0) },
                onConsumePDFNavigation: { token in
                    if let document {
                        foundation.consumePDFNavigation(token: token, for: document)
                    }
                },
                onPDFPageChange: { page in
                    if let document {
                        foundation.updateSession(document: document) { $0.viewport.page = page }
                    }
                },
                onStudyModeChange: { active in
                    isPDFStudyNoteActive = active
                    onStudyModeChange?(active)
                },
                onCompactHUDVisibilityChange: { visible in
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isCompactChromeVisible = visible
                    }
                }
            )
            .id(document?.id)
        }
    }

    private var stageContent: some View {
        primaryStageBody
            .background(appearance.theme.canvas)
            .safeAreaInset(edge: .top, spacing: 0) {
                if IPadDocumentHostChromePolicy.shouldShowOpenTabsStrip(
                    openTabCount: workspace.openTabs.count,
                    hidesCompactPDFChrome: hidesCompactPDFChrome
                ) {
                    IPadOpenTabsStrip(activeDocumentID: document?.id) { tab in
                        isPDFStudyNoteActive = false
                        foundation.activateCompanion(tab)
                        activeCompanionPane = .companion
                    }
                }
            }
            .navigationTitle(IPadDocumentHostChromePolicy.navigationBarTitle(hasDocument: document != nil))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(hidesCompactPDFChrome ? .hidden : .visible, for: .navigationBar)
            .overlay(alignment: .topLeading) {
                if hidesCompactPDFChrome, let onBackToLibrary {
                    Button {
                        onBackToLibrary()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(appearance.theme.surface.opacity(0.85)))
                            .overlay(Circle().strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 7)
                    .padding(.top, 3)
                    .accessibilityLabel(String(localized: "Back to Library"))
                    .accessibilityIdentifier("leafspan.host.backToLibrary")
                }
            }
    }

    private func withStateObservers<Content: View>(_ content: Content) -> some View {
        content
            .onChange(of: activeCompanionPane) { _, pane in
                let target: LeafspanWorkspaceFocusedPane = pane == .companion ? .companion : .primary
                if foundation.interaction.companionDocumentID != nil,
                   foundation.interaction.focusedPane != target {
                    foundation.focusPane(target)
                }
            }
            .onChange(of: foundation.interaction.focusedPane) { _, pane in
                let target: IPadCompanionPane = pane == .companion ? .companion : .primary
                if activeCompanionPane != target {
                    activeCompanionPane = target
                }
            }
            .onChange(of: document?.id) { _, _ in
                isPDFStudyNoteActive = false
                isCompactChromeVisible = false
            }
            .onChange(of: foundation.interaction.companionDocumentID) { _, newID in
                if newID == nil && isPDFStudyNoteActive {
                    isPDFStudyNoteActive = false
                }
            }
            .onChange(of: foundation.isCompanionBoundToPrimaryStudyNote) { _, isBound in
                if !isBound && isPDFStudyNoteActive {
                    isPDFStudyNoteActive = false
                }
            }
            .onChange(of: foundation.isSplit) { _, isSplit in
                let nextChrome = IPadDocumentHostChromePolicy.resolvedCompactChromeVisibilityAfterSplitChange(
                    isCompactChromeVisible: isCompactChromeVisible,
                    isSplit: isSplit
                )
                if isCompactChromeVisible != nextChrome {
                    isCompactChromeVisible = nextChrome
                }
            }
            .onChange(of: showsDocumentSwitcher) { _, isPresented in
                if isPresented {
                    popoverFollowUpTask?.cancel()
                    popoverFollowUpTask = nil
                    pendingSwitcherFollowUp = nil
                }
            }
            .onChange(of: isChoosingCompanion) { _, isPresented in
                if isPresented {
                    pendingCompanionPickerFollowUp = nil
                }
            }
            .onChange(of: foundation.interaction.inspector) { _, inspector in
                if inspector == .properties || inspector == .relationships {
                    pendingInspectorFollowUp = nil
                }
            }
            .onDisappear {
                popoverFollowUpTask?.cancel()
                popoverFollowUpTask = nil
                pendingSwitcherFollowUp = nil
                pendingCompanionPickerFollowUp = nil
                pendingInspectorFollowUp = nil
            }
    }

    private func withCompanionAndAppearanceSheets<Content: View>(_ content: Content) -> some View {
        content
            .sheet(
                isPresented: $isChoosingCompanion,
                onDismiss: {
                    if let followUp = IPadDocumentHostModalFollowUpPolicy.consumePending(
                        &pendingCompanionPickerFollowUp
                    ) {
                        performHostModalFollowUp(followUp)
                    }
                }
            ) {
                IPadCompanionDocumentPicker(
                    documents: eligibleCompanionDocuments,
                    onSelect: { selected in
                        requestCompanionPickerFollowUp(.openSplit(selected))
                    }
                )
                .environmentObject(appearance)
            }
            .sheet(
                isPresented: Binding(
                    get: { horizontalSizeClass == .compact && showsAppearancePopover },
                    set: { showsAppearancePopover = $0 }
                )
            ) {
                NavigationStack {
                    IPadAppearancePopover()
                        .environmentObject(appearance)
                        .environmentObject(platform)
                        .navigationTitle(String(localized: "Appearance"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(String(localized: "Done")) { showsAppearancePopover = false }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
    }

    private func withInspectorAndPaywallSheets<Content: View>(_ content: Content) -> some View {
        content
            .sheet(isPresented: $showingProPaywall) {
                IPadProPaywallView(highlightedFeature: .relationships)
                    .environmentObject(purchases)
                    .environmentObject(appearance)
            }
            .sheet(isPresented: $showsMarkdownExportSheet) {
                if let activeDoc = document, activeDoc.kind == .markdown {
                    IPadMarkdownExportSheet(
                        document: activeDoc,
                        communityTheme: appearance.activeCommunityTheme,
                        theme: appearance.theme
                    )
                }
            }
            .sheet(
                isPresented: Binding(
                    get: {
                        foundation.interaction.inspector == .properties
                            || foundation.interaction.inspector == .relationships
                    },
                    set: { isPresented in
                        if !isPresented,
                           foundation.interaction.inspector == .properties
                            || foundation.interaction.inspector == .relationships {
                            foundation.closeInspector()
                        }
                    }
                ),
                onDismiss: {
                    if let followUp = IPadDocumentHostModalFollowUpPolicy.consumePending(
                        &pendingInspectorFollowUp
                    ) {
                        performHostModalFollowUp(followUp)
                    }
                }
            ) {
                if let inspected = inspectedDocument {
                    NavigationStack {
                        IPadDocumentInfoView(
                            document: inspected,
                            workspaceRoot: workspaceRoot,
                            onSelectBacklink: { target in
                                requestInspectorFollowUp(.openPrimary(target))
                            },
                            onOpenBacklinkInSplit: { target in
                                requestInspectorFollowUp(.openSplit(target))
                            }
                        )
                        .navigationTitle(
                            foundation.interaction.inspector == .relationships
                                ? String(localized: "Links & Backlinks")
                                : String(localized: "Document Info")
                        )
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(String(localized: "Done")) {
                                    foundation.closeInspector()
                                }
                                .accessibilityIdentifier("leafspan.docInfo.done")
                            }
                        }
                    }
                    .environmentObject(workspace)
                    .environmentObject(appearance)
                    .environmentObject(platform)
                    .presentationDetents([.medium, .large])
                }
            }
    }

    @ToolbarContentBuilder
    private var documentToolbarContent: some ToolbarContent {
            ToolbarItem(placement: .topBarLeading) {
                if let onBackToLibrary {
                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            if foundation.isSplit {
                                foundation.activateCompanion(nil)
                            }
                            onBackToLibrary()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14.5, weight: .semibold))
                            if IPadDocumentHostChromePolicy.showsBackToLibraryText(isCompact: horizontalSizeClass == .compact) {
                                Text(String(localized: "Library"))
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                    .accessibilityLabel(String(localized: "Back to Library"))
                    .accessibilityIdentifier("leafspan.host.backToLibrary")
                }
            }

            if let document {
                if horizontalSizeClass == .compact {
                    ToolbarItem(placement: .principal) {
                        documentSwitcherButton(for: document)
                    }
                } else {
                    ToolbarItem(placement: .topBarLeading) {
                        documentSwitcherButton(for: document)
                    }
                }
            }

            if horizontalSizeClass != .compact && foundation.isSplit && !(document?.kind == .pdf && isPDFStudyNoteActive) {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if let currentDoc = document, let compDoc = companionDocument {
                        Button {
                            swapPrimaryAndCompanion(current: currentDoc, companion: compDoc)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .accessibilityLabel(String(localized: "Swap Panes"))
                    }

                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                            foundation.activateCompanion(nil)
                        }
                    } label: {
                        Label(String(localized: "Close Companion"), systemImage: "xmark.rectangle")
                    }
                    .accessibilityIdentifier("leafspan.host.closeCompanion")
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if horizontalSizeClass != .compact {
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

                if let document {
                    Menu {
                        if document.kind == .markdown, let commands = documentCommands {
                            Button {
                                commands.toggleSplit()
                            } label: {
                                Label(
                                    commands.isSplitActive
                                        ? String(localized: "Exit Split View")
                                        : String(localized: "Split View"),
                                    systemImage: commands.isSplitActive ? "rectangle" : "rectangle.split.2x1"
                                )
                            }
                            Divider()
                        }

                        if !eligibleCompanionDocuments.isEmpty {
                            Button {
                                isChoosingCompanion = true
                            } label: {
                                Label(String(localized: "Choose Companion…"), systemImage: "rectangle.split.2x1")
                            }
                            if foundation.isSplit {
                                if horizontalSizeClass == .compact,
                                   !(document.kind == .pdf && isPDFStudyNoteActive),
                                   let compDoc = companionDocument {
                                    Button {
                                        swapPrimaryAndCompanion(current: document, companion: compDoc)
                                    } label: {
                                        Label(String(localized: "Swap Panes"), systemImage: "arrow.left.arrow.right")
                                    }
                                }
                                Button(role: .destructive) {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        isPDFStudyNoteActive = false
                                        foundation.activateCompanion(nil)
                                    }
                                } label: {
                                    Label(String(localized: "Close Companion"), systemImage: "xmark.rectangle")
                                }
                            }
                            Divider()
                        }

                        Button {
                            foundation.setInspector(.properties)
                        } label: {
                            Label(String(localized: "Document Info"), systemImage: "info.circle")
                        }

                        Button {
                            if purchases.allows(.relationships) {
                                foundation.setInspector(.relationships)
                            } else {
                                showingProPaywall = true
                            }
                        } label: {
                            Label(
                                LeafspanProAccess.menuTitle(
                                    String(localized: "Links & Backlinks"),
                                    for: .relationships,
                                    unlocked: purchases.allows(.relationships)
                                ),
                                systemImage: "link"
                            )
                        }

                        if document.kind == .markdown {
                            Button {
                                showsMarkdownExportSheet = true
                            } label: {
                                Label(String(localized: "Export & Print…"), systemImage: "printer")
                            }
                            .accessibilityIdentifier("leafspan.host.markdownExport")
                        }

                        Button {
                            platform.share(url: document.url)
                        } label: {
                            Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                        }

                        Divider()

                        if horizontalSizeClass == .compact {
                            Button {
                                showsAppearancePopover = true
                            } label: {
                                Label(String(localized: "Appearance…"), systemImage: "textformat.size")
                            }
                        }

                        Button {
                            platform.requestSettings()
                        } label: {
                            Label(String(localized: "Settings…"), systemImage: "gearshape")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel(String(localized: "Document"))
                    .accessibilityIdentifier("leafspan.host.documentMenu")
                }
            }
        }


    private var usesSystemGlassToolbar: Bool {
        if #available(iOS 26.0, *) {
            return true
        }
        return false
    }

    private func documentSwitcherButton(for document: LeafspanDocument) -> some View {
        let isCompact = horizontalSizeClass == .compact
        let drawsCustomCapsule = IPadDocumentHostChromePolicy.shouldDrawCustomSwitcherCapsule(
            usesSystemGlassToolbar: usesSystemGlassToolbar
        )
        let titleMaxChars = IPadDocumentHostChromePolicy.documentSwitcherTitleMaxChars(
            isCompact: isCompact,
            isSplit: foundation.isSplit
        )
        let maxWidth = IPadDocumentHostChromePolicy.documentSwitcherMaxWidth(
            isCompact: isCompact,
            isSplit: foundation.isSplit
        )
        return Button {
            showsDocumentSwitcher.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: document.kind.iPadSymbolName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(document.kind.iPadTint(theme: appearance.theme))
                Text(compactDocumentTitle(document.name, maxChars: titleMaxChars))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(appearance.theme.mutedInk)
            }
            .padding(.horizontal, drawsCustomCapsule ? (isCompact ? 8 : 12) : (isCompact ? 6 : 8))
            .padding(.vertical, drawsCustomCapsule ? 6 : 4)
            .frame(maxWidth: maxWidth)
            .background {
                if drawsCustomCapsule {
                    Capsule(style: .continuous)
                        .fill(appearance.theme.surface.opacity(0.92))
                }
            }
            .overlay {
                if drawsCustomCapsule {
                    Capsule(style: .continuous)
                        .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
                }
            }
            .frame(
                minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(document.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("leafspan.host.documentSwitcher")
        .simultaneousGesture(
            DragGesture(minimumDistance: 28)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                    switchAdjacentOpenTab(step: value.translation.width < 0 ? 1 : -1)
                }
        )
        .popover(
            isPresented: Binding(
                get: { horizontalSizeClass != .compact && showsDocumentSwitcher },
                set: { showsDocumentSwitcher = $0 }
            ),
            arrowEdge: .top
        ) {
            documentSwitcherPopover(current: document)
        }
        .sheet(
            isPresented: Binding(
                get: { horizontalSizeClass == .compact && showsDocumentSwitcher },
                set: { showsDocumentSwitcher = $0 }
            ),
            onDismiss: {
                executePendingSwitcherFollowUp()
            }
        ) {
            NavigationStack {
                documentSwitcherPopover(current: document)
                    .navigationTitle(String(localized: "Documents"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "Done")) {
                                pendingSwitcherFollowUp = nil
                                showsDocumentSwitcher = false
                            }
                            .accessibilityIdentifier("leafspan.documentSwitcher.done")
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func compactDocumentTitle(_ name: String, maxChars: Int) -> String {
        guard maxChars > 1, name.count > maxChars else { return name }
        return String(name.prefix(maxChars - 1)) + "…"
    }

    private func documentSwitcherPopover(current: LeafspanDocument) -> some View {
        IPadDocumentSwitcherPopoverView(
            current: current,
            onSelectPrimary: { doc in
                pendingSwitcherFollowUp = nil
                showsDocumentSwitcher = false
                if doc.id != current.id {
                    workspace.selectedDocument = doc
                }
            },
            onFollowUp: { followUp in
                requestSwitcherFollowUp(followUp)
            }
        )
        .environmentObject(workspace)
        .environmentObject(foundation)
        .environmentObject(appearance)
    }

    private func requestSwitcherFollowUp(_ followUp: IPadDocumentSwitcherFollowUp) {
        popoverFollowUpTask?.cancel()
        popoverFollowUpTask = nil
        let plan = IPadDocumentSwitcherFollowUpPolicy.planRequest(
            followUp,
            isCompact: horizontalSizeClass == .compact
        )
        pendingSwitcherFollowUp = plan.pendingFollowUp
        if plan.shouldDismissSwitcher {
            showsDocumentSwitcher = false
        }
        if let immediate = plan.immediateFollowUp {
            performSwitcherFollowUp(immediate)
        } else if plan.shouldSchedulePopoverFollowUp {
            popoverFollowUpTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, !showsDocumentSwitcher else { return }
                executePendingSwitcherFollowUp()
            }
        }
    }

    private func executePendingSwitcherFollowUp() {
        guard let followUp = IPadDocumentSwitcherFollowUpPolicy.consumePending(&pendingSwitcherFollowUp) else {
            return
        }
        performSwitcherFollowUp(followUp)
    }

    private func performSwitcherFollowUp(_ followUp: IPadDocumentSwitcherFollowUp) {
        switch followUp {
        case .quickOpen:
            platform.requestQuickOpen()
        case .documentInfo:
            foundation.setInspector(.properties)
        case .setCompanion(let doc):
            performHostModalFollowUp(.openSplit(doc))
        case .clearCompanion:
            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                isPDFStudyNoteActive = false
                foundation.activateCompanion(nil)
            }
        }
    }

    private func requestCompanionPickerFollowUp(_ followUp: IPadDocumentHostModalFollowUp) {
        let plan = IPadDocumentHostModalFollowUpPolicy.planRequest(
            followUp,
            isCompact: horizontalSizeClass == .compact
        )
        pendingCompanionPickerFollowUp = plan.pendingFollowUp
        if let immediate = plan.immediateFollowUp {
            performHostModalFollowUp(immediate)
        }
    }

    private func requestInspectorFollowUp(_ followUp: IPadDocumentHostModalFollowUp) {
        let plan = IPadDocumentHostModalFollowUpPolicy.planRequest(
            followUp,
            isCompact: horizontalSizeClass == .compact
        )
        pendingInspectorFollowUp = plan.pendingFollowUp
        if plan.shouldDismissModal {
            foundation.closeInspector()
        }
        if let immediate = plan.immediateFollowUp {
            performHostModalFollowUp(immediate)
        }
    }

    private func performHostModalFollowUp(_ followUp: IPadDocumentHostModalFollowUp) {
        switch followUp {
        case .openPrimary(let target):
            workspace.selectedDocument = target
        case .openSplit(let target):
            guard target.id != document?.id else { return }
            isPDFStudyNoteActive = false
            foundation.activateCompanion(target)
            activeCompanionPane = .companion
        }
    }

    private func swapPrimaryAndCompanion(
        current: LeafspanDocument,
        companion: LeafspanDocument
    ) {
        isPDFStudyNoteActive = false
        if foundation.interaction.primaryDocumentID == current.id
            && foundation.interaction.companionDocumentID == companion.id {
            foundation.swapPrimaryAndCompanion()
        } else {
            foundation.activatePrimary(companion)
            foundation.activateCompanion(current)
        }
        workspace.selectedDocument = companion
    }

    private func switchAdjacentOpenTab(step: Int) {
        let tabs = workspace.openTabs
        guard tabs.count >= 2,
              let currentID = document?.id,
              let idx = tabs.firstIndex(where: { $0.id == currentID }) else { return }
        let nextIndex = (idx + step + tabs.count) % tabs.count
        let target = tabs[nextIndex]
        guard target.id != currentID else { return }
        workspace.selectedDocument = target
    }

    private func currentPresentationMode(
        for target: LeafspanDocument
    ) -> LeafspanDocumentPresentationMode? {
        foundation.session(for: target).presentationMode
    }

    private func updatePresentationMode(
        _ mode: LeafspanDocumentPresentationMode,
        for target: LeafspanDocument
    ) {
        foundation.updateSession(document: target) { session in
            session.presentationMode = mode
        }
    }
}
