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
    @State private var activeCompanionPane: IPadCompanionPane = .primary
    @State private var isPDFStudyNoteActive = false
    @State private var isCompactChromeVisible = false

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
        Group {
            if let document,
               let companionDocument,
               foundation.isSplit,
               !(document.kind == .pdf && isPDFStudyNoteActive) {
                IPadCompanionHost(
                    activePane: $activeCompanionPane,
                    primaryTitle: document.name,
                    companionTitle: companionDocument.name
                ) {
                    LeafspanDocumentDetail(
                        document: document,
                        workspaceRoot: workspaceRoot,
                        initialPresentationMode: currentPresentationMode(for: document),
                        onPresentationModeChange: { updatePresentationMode($0, for: document) },
                        initialPDFPage: foundation.session(for: document).viewport.page,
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
                        initialPDFPage: foundation.session(for: companionDocument).viewport.page,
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
                    initialPDFPage: document.flatMap { foundation.session(for: $0).viewport.page },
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
        .background(appearance.theme.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            if IPadDocumentHostChromePolicy.shouldShowOpenTabsStrip(
                openTabCount: workspace.openTabs.count,
                hidesCompactPDFChrome: hidesCompactPDFChrome
            ) {
                openTabsStrip
            }
        }
        .navigationTitle(document?.name ?? "Leafspan")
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
        .onChange(of: foundation.isSplit) { _, isSplit in
            let nextChrome = IPadDocumentHostChromePolicy.resolvedCompactChromeVisibilityAfterSplitChange(
                isCompactChromeVisible: isCompactChromeVisible,
                isSplit: isSplit
            )
            if isCompactChromeVisible != nextChrome {
                isCompactChromeVisible = nextChrome
            }
        }

        .sheet(isPresented: $isChoosingCompanion) {
            IPadCompanionDocumentPicker(
                documents: eligibleCompanionDocuments,
                onSelect: { selected in
                    isPDFStudyNoteActive = false
                    foundation.activateCompanion(selected)
                    activeCompanionPane = .companion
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
        .sheet(isPresented: $showingProPaywall) {
            IPadProPaywallView()
                .environmentObject(purchases)
                .environmentObject(appearance)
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
            )
        ) {
            if let inspected = inspectedDocument {
                NavigationStack {
                    IPadDocumentInfoView(
                        document: inspected,
                        workspaceRoot: workspaceRoot,
                        onSelectBacklink: { target in
                            foundation.closeInspector()
                            workspace.selectedDocument = target
                        },
                        onOpenBacklinkInSplit: { target in
                            foundation.closeInspector()
                            isPDFStudyNoteActive = false
                            foundation.activateCompanion(target)
                            activeCompanionPane = .companion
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
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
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
                            Text(String(localized: "Library"))
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                    .accessibilityIdentifier("leafspan.host.backToLibrary")
                }

                if horizontalSizeClass != .compact && foundation.isSplit && !(document?.kind == .pdf && isPDFStudyNoteActive) {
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
                        Label(String(localized: "Close Companion"), systemImage: "sidebar.left")
                    }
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
                            Label(String(localized: "Links & Backlinks"), systemImage: "link")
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
                }
            }
        }
    }


    private func documentSwitcherButton(for document: LeafspanDocument) -> some View {
        Button {
            showsDocumentSwitcher.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: document.kind.iPadSymbolName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(document.kind.iPadTint(theme: appearance.theme))
                Text(compactDocumentTitle(document.name, maxChars: horizontalSizeClass == .compact ? 18 : 24))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(appearance.theme.mutedInk)
            }
            .padding(.horizontal, horizontalSizeClass == .compact ? 8 : 12)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(appearance.theme.surface.opacity(0.92))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(appearance.theme.hairline, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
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
            )
        ) {
            NavigationStack {
                documentSwitcherPopover(current: document)
                    .navigationTitle(String(localized: "Documents"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "Done")) { showsDocumentSwitcher = false }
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
        let openList = workspace.openTabs
        let openIDs = Set(openList.map(\.id))
        let recentOnly = workspace.recentDocuments.filter { !openIDs.contains($0.id) }.prefix(8)
        let canSetCompanion = true

        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !openList.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "Open Documents"))
                                .font(.caption2.weight(.semibold))
                                .textCase(.uppercase)
                                .tracking(0.5)
                                .foregroundStyle(appearance.theme.mutedInk)
                                .padding(.horizontal, 10)
                            ForEach(openList) { doc in
                                switcherRow(doc: doc, current: current, canSetCompanion: canSetCompanion)
                            }
                        }
                    }

                    if !recentOnly.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "Recent Documents"))
                                .font(.caption2.weight(.semibold))
                                .textCase(.uppercase)
                                .tracking(0.5)
                                .foregroundStyle(appearance.theme.mutedInk)
                                .padding(.horizontal, 10)
                            ForEach(Array(recentOnly)) { doc in
                                switcherRow(doc: doc, current: current, canSetCompanion: canSetCompanion)
                            }
                        }
                    }
                }
                .padding(12)
            }

            Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)

            HStack(spacing: 10) {
                Button {
                    showsDocumentSwitcher = false
                    platform.requestQuickOpen()
                } label: {
                    Label(String(localized: "Quick Open"), systemImage: "magnifyingglass")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance.theme.surface))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button {
                    showsDocumentSwitcher = false
                    foundation.setInspector(.properties)
                } label: {
                    Label(String(localized: "Document Info"), systemImage: "info.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .adaptivePopoverFrame(width: 320, height: 390)
        .background(appearance.theme.canvas)
    }

    private func switcherRow(doc: LeafspanDocument, current: LeafspanDocument, canSetCompanion: Bool) -> some View {
        let isPrimary = doc.id == current.id
        let isCompanion = foundation.interaction.companionDocumentID == doc.id && foundation.isSplit
        return HStack(spacing: 8) {
            Button {
                showsDocumentSwitcher = false
                if !isPrimary {
                    workspace.selectedDocument = doc
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: doc.kind.iPadSymbolName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(doc.kind.iPadTint(theme: appearance.theme))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(doc.name)
                            .font(.subheadline.weight(isPrimary ? .semibold : .regular))
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(1)
                        Text(doc.url.deletingLastPathComponent().lastPathComponent)
                            .font(.caption2)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if isPrimary {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(appearance.theme.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if canSetCompanion && !isPrimary {
                Button {
                    showsDocumentSwitcher = false
                    isPDFStudyNoteActive = false
                    foundation.activateCompanion(doc)
                    activeCompanionPane = .companion
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isCompanion ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isCompanion ? appearance.theme.selectionFill : appearance.theme.surface)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Set as Companion"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isPrimary ? appearance.theme.selectionFill : Color.clear)
        )
    }

    private var openTabsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(workspace.openTabs) { tab in
                    openTabChip(for: tab)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
        .background(appearance.theme.sidebarCanvas.opacity(0.95))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.theme.hairline)
                .frame(height: 0.5)
        }
    }

    private func openTabChip(for tab: LeafspanDocument) -> some View {
        let isActive = tab.id == document?.id
        return HStack(spacing: 6) {
            Button {
                if workspace.selectedDocument?.id != tab.id {
                    workspace.selectedDocument = tab
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: tab.kind.iPadSymbolName)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isActive ? appearance.theme.accent : tab.kind.iPadTint(theme: appearance.theme))
                    Text(tab.name)
                        .font(.caption.weight(isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? appearance.theme.ink : appearance.theme.secondaryInk)
                        .lineLimit(1)
                        .frame(maxWidth: 160, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    if foundation.interaction.companionDocumentID == tab.id {
                        foundation.activateCompanion(nil)
                    }
                    workspace.closeTab(tab)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(appearance.theme.mutedInk)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Close Tab"))
            .accessibilityIdentifier("leafspan.document.tab.close.\(tab.id)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(isActive ? appearance.theme.canvas : appearance.theme.surface.opacity(0.65))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(isActive ? appearance.theme.accent.opacity(0.35) : appearance.theme.hairline, lineWidth: 0.75)
        )
        .hoverEffect(.highlight)
        .contextMenu {
            openTabChipContextMenu(for: tab)
        }
    }

    @ViewBuilder
    private func openTabChipContextMenu(for tab: LeafspanDocument) -> some View {
        if tab.id != document?.id {
            Button {
                isPDFStudyNoteActive = false
                foundation.activateCompanion(tab)
                activeCompanionPane = .companion
            } label: {
                Label(String(localized: "Open in Split View"), systemImage: "rectangle.split.2x1")
            }
        }
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                if foundation.interaction.companionDocumentID == tab.id {
                    foundation.activateCompanion(nil)
                }
                workspace.closeTab(tab)
            }
        } label: {
            Label(String(localized: "Close Tab"), systemImage: "xmark")
        }
        if workspace.openTabs.count > 1 {
            Button {
                let others = workspace.openTabs.filter { $0.id != tab.id }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    if foundation.interaction.companionDocumentID != nil {
                        foundation.activateCompanion(nil)
                    }
                    workspace.selectedDocument = tab
                    for other in others {
                        workspace.closeTab(other)
                    }
                }
            } label: {
                Label(String(localized: "Close Other Tabs"), systemImage: "xmark.circle")
            }
        }
        Divider()
        Button(role: .destructive) {
            let allTabs = workspace.openTabs
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                foundation.activateCompanion(nil)
                for item in allTabs {
                    workspace.closeTab(item)
                }
            }
        } label: {
            Label(String(localized: "Close All Tabs"), systemImage: "xmark.square")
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
