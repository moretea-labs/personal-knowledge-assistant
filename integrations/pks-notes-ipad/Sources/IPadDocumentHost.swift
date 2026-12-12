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
                    }
                )
                .id(document?.id)
            }
        }
        .background(appearance.theme.canvas)
        .safeAreaInset(edge: .top, spacing: 0) {
            if workspace.openTabs.count >= 2 {
                openTabsStrip
            }
        }
        .navigationTitle(document?.name ?? "Leafspan")
        .navigationBarTitleDisplayMode(.inline)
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
                            Button(String(localized: "Close")) {
                                foundation.closeInspector()
                            }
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

                if foundation.isSplit && !(document?.kind == .pdf && isPDFStudyNoteActive) {
                    if let currentDoc = document, let compDoc = companionDocument {
                        Button {
                            isPDFStudyNoteActive = false
                            workspace.selectedDocument = compDoc
                            foundation.activateCompanion(currentDoc)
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
                ToolbarItem(placement: .principal) {
                    Button {
                        showsDocumentSwitcher.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: document.kind.iPadSymbolName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(document.kind.iPadTint(theme: appearance.theme))
                            Text(document.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(appearance.theme.ink)
                                .lineLimit(1)
                                .frame(maxWidth: horizontalSizeClass == .compact ? 150 : 260)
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
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 28)
                            .onEnded { value in
                                guard abs(value.translation.width) > abs(value.translation.height) * 1.4 else { return }
                                switchAdjacentOpenTab(step: value.translation.width < 0 ? 1 : -1)
                            }
                    )
                    .popover(isPresented: $showsDocumentSwitcher, arrowEdge: .top) {
                        documentSwitcherPopover(current: document)
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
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

                if let document {
                    Menu {
                        if document.kind == .markdown, let commands = documentCommands {
                            Button {
                                commands.toggleSplit()
                            } label: {
                                Label(String(localized: "Split / Read"), systemImage: "rectangle.split.2x1")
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
                                Button(role: .destructive) {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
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
                        if let compID = foundation.interaction.companionDocumentID, compID != tab.id {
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

private struct IPadDocumentInfoView: View {
    let document: LeafspanDocument
    let workspaceRoot: URL?
    let onSelectBacklink: (LeafspanDocument) -> Void
    var onOpenBacklinkInSplit: ((LeafspanDocument) -> Void)? = nil

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var platform: IPadPlatformServices

    @State private var backlinks: [LeafspanDocument] = []
    @State private var isLoadingBacklinks = true
    @State private var outlinks = LeafspanOutlinkScanResult()
    @State private var isLoadingOutlinks = true
    @Environment(\.openURL) private var openURL
    @State private var copiedPath = false
    @State private var sizeText = "—"
    @State private var modifiedText = "—"
    @State private var extraMetrics: [(label: String, value: String)] = []

    private var relativePath: String {
        guard let workspaceRoot else { return document.url.lastPathComponent }
        let rootPath = workspaceRoot.standardizedFileURL.path
        let docPath = document.url.standardizedFileURL.path
        if docPath.hasPrefix(rootPath + "/") {
            return String(docPath.dropFirst(rootPath.count + 1))
        }
        return document.url.lastPathComponent
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: document.kind.iPadSymbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(document.kind.iPadTint(theme: appearance.theme))
                        .frame(width: 40, height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(appearance.theme.surface)
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(document.name)
                            .font(.headline)
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(2)
                        Text(relativePath)
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .lineLimit(2)
                    }
                }

                VStack(spacing: 0) {
                    infoRow(label: String(localized: "Size"), value: sizeText)
                    Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
                    infoRow(label: String(localized: "Modified"), value: modifiedText)
                    ForEach(Array(extraMetrics.enumerated()), id: \.offset) { _, metric in
                        Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)
                        infoRow(label: metric.label, value: metric.value)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(appearance.theme.surface)
                )

                Button {
                    platform.copyText(relativePath)
                    copiedPath = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.2))
                        copiedPath = false
                    }
                } label: {
                    Label(
                        copiedPath ? String(localized: "Copied") : String(localized: "Copy Path"),
                        systemImage: copiedPath ? "checkmark" : "doc.on.doc"
                    )
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)

                if document.kind == .markdown {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(String(localized: "Outgoing Links"))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(appearance.theme.secondaryInk)
                            Spacer()
                            if !isLoadingOutlinks {
                                Text("\(outlinks.documents.count + outlinks.webLinks.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(appearance.theme.mutedInk)
                            }
                        }

                        if isLoadingOutlinks {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        } else if outlinks.isEmpty {
                            Text(String(localized: "No outgoing links in this note."))
                                .font(.footnote)
                                .foregroundStyle(appearance.theme.mutedInk)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(outlinks.documents) { linkDoc in
                                    HStack(spacing: 8) {
                                        Button {
                                            onSelectBacklink(linkDoc)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: linkDoc.kind.iPadSymbolName)
                                                    .font(.subheadline)
                                                    .foregroundStyle(linkDoc.kind.iPadTint(theme: appearance.theme))
                                                Text(linkDoc.name)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(appearance.theme.ink)
                                                    .lineLimit(1)
                                                Spacer(minLength: 0)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        if let onOpenBacklinkInSplit {
                                            Button {
                                                onOpenBacklinkInSplit(linkDoc)
                                            } label: {
                                                Image(systemName: "rectangle.split.2x1")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(appearance.theme.secondaryInk)
                                                    .frame(width: 28, height: 28)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(String(localized: "Open in Split View"))
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                }

                                ForEach(outlinks.webLinks) { webLink in
                                    Button {
                                        openURL(webLink.url)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "globe")
                                                .font(.subheadline)
                                                .foregroundStyle(appearance.theme.secondaryInk)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(webLink.label)
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(appearance.theme.ink)
                                                    .lineLimit(1)
                                                Text(webLink.host)
                                                    .font(.caption2)
                                                    .foregroundStyle(appearance.theme.mutedInk)
                                                    .lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                            Image(systemName: "arrow.up.right")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(appearance.theme.mutedInk)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(appearance.theme.surface)
                                    )
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(String(localized: "Backlinks"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(appearance.theme.secondaryInk)
                        Spacer()
                        if !isLoadingBacklinks {
                            Text("\(backlinks.count)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(appearance.theme.mutedInk)
                        }
                    }

                    if isLoadingBacklinks {
                        HStack {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    } else if backlinks.isEmpty {
                        Text(String(localized: "No backlinks found in this workspace."))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.mutedInk)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(backlinks) { linkDoc in
                                HStack(spacing: 8) {
                                    Button {
                                        onSelectBacklink(linkDoc)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "arrow.turn.down.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.accent)
                                            Text(linkDoc.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(appearance.theme.ink)
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if let onOpenBacklinkInSplit {
                                        Button {
                                            onOpenBacklinkInSplit(linkDoc)
                                        } label: {
                                            Image(systemName: "rectangle.split.2x1")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.secondaryInk)
                                                .frame(width: 28, height: 28)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(String(localized: "Open in Split View"))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(appearance.theme.surface)
                                )
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(appearance.theme.canvas)
        .task(id: document.id) {
            isLoadingBacklinks = true
            let targetURL = document.url
            let targetKind = document.kind
            let meta = await Task.detached(priority: .utility) { () -> (String, String, [(String, String)]) in
                let fm = FileManager.default
                let attrs = try? fm.attributesOfItem(atPath: targetURL.path)
                var totalBytes: Int64 = (attrs?[.size] as? Int64) ?? 0
                if targetKind == .handwritten,
                   let enumerator = fm.enumerator(
                       at: targetURL,
                       includingPropertiesForKeys: [.fileSizeKey],
                       options: [.skipsHiddenFiles]
                   ) {
                    var bundleSum: Int64 = 0
                    for case let fileURL as URL in enumerator {
                        if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
                           let size = values.fileSize {
                            bundleSum += Int64(size)
                        }
                    }
                    if bundleSum > 0 { totalBytes = bundleSum }
                }
                let size = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                let modified = (attrs?[.modificationDate] as? Date)
                    .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—"

                var metrics: [(String, String)] = []
                switch targetKind {
                case .markdown:
                    if let loaded = try? IPadCoordinatedFileReader.loadMarkdown(from: targetURL) {
                        let text = loaded.draft
                        let cjkCount = text.unicodeScalars.filter {
                            (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value)
                        }.count
                        let latinWords = text
                            .components(separatedBy: CharacterSet.alphanumerics.inverted)
                            .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { $0.value < 0x3000 } }
                            .count
                        let totalUnits = cjkCount + latinWords
                        let minutes = max(1, Int(ceil(Double(totalUnits) / 260.0)))
                        metrics.append((String(localized: "Words"), "\(totalUnits)"))
                        metrics.append((String(localized: "Reading Time"), String(format: String(localized: "~%d min"), minutes)))
                    }
                case .handwritten:
                    let descURL = targetURL.appendingPathComponent("document.json", isDirectory: false)
                    if let data = try? Data(contentsOf: descURL),
                       let desc = try? JSONDecoder().decode(LeafspanInkDocumentDescriptor.self, from: data) {
                        if desc.canvasMode == .infinite {
                            metrics.append((String(localized: "Canvas"), String(localized: "Infinite Canvas")))
                        } else {
                            metrics.append((String(localized: "Pages"), "\(desc.pages.count)"))
                        }
                        if !desc.nodes.isEmpty {
                            metrics.append((String(localized: "Shapes"), "\(desc.nodes.count)"))
                        }
                        let hasOCR = desc.recognizedTextByPage.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        if hasOCR {
                            metrics.append((String(localized: "Handwriting OCR"), String(localized: "Indexed")))
                        }
                    }
                case .pdf:
                    if let pdf = PDFDocument(url: targetURL) {
                        metrics.append((String(localized: "Pages"), "\(pdf.pageCount)"))
                    }
                default:
                    break
                }
                return (size, modified, metrics)
            }.value
            sizeText = meta.0
            modifiedText = meta.1
            extraMetrics = meta.2
            isLoadingOutlinks = true
            async let loadedBacklinks = workspace.backlinks(for: document)
            async let loadedOutlinks = workspace.outlinks(for: document)
            backlinks = await loadedBacklinks
            outlinks = await loadedOutlinks
            isLoadingBacklinks = false
            isLoadingOutlinks = false
        }
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(appearance.theme.secondaryInk)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(appearance.theme.ink)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct IPadCompanionDocumentPicker: View {
    enum KindFilter: String, CaseIterable, Identifiable {
        case all, notes, handwritten, pdfs
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: String(localized: "All Files")
            case .notes: String(localized: "Notes")
            case .handwritten: String(localized: "Handwritten")
            case .pdfs: String(localized: "PDFs")
            }
        }
    }

    let documents: [LeafspanDocument]
    let onSelect: (LeafspanDocument) -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var query = ""
    @State private var selectedKind: KindFilter = .all
    @State private var visibleLimit = 30

    private var filtered: [LeafspanDocument] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return documents.filter { doc in
            switch selectedKind {
            case .all: break
            case .notes: guard doc.kind == .markdown else { return false }
            case .handwritten: guard doc.kind == .handwritten else { return false }
            case .pdfs: guard doc.kind == .pdf else { return false }
            }
            if q.isEmpty { return true }
            return doc.name.localizedCaseInsensitiveContains(q)
                || doc.url.lastPathComponent.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let allMatches = filtered
        let slice = allMatches.prefix(visibleLimit)
        let prefetchIdx = max(0, slice.count - 5)
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(KindFilter.allCases) { kind in
                            let isSelected = selectedKind == kind
                            Button {
                                selectedKind = kind
                                visibleLimit = 30
                            } label: {
                                Text(kind.title)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? appearance.theme.accent : appearance.theme.surface)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                List {
                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, doc in
                        Button {
                            onSelect(doc)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: doc.kind.iPadSymbolName)
                                    .foregroundStyle(doc.kind.iPadTint(theme: appearance.theme))
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(appearance.theme.ink)
                                    Text(doc.url.deletingLastPathComponent().lastPathComponent)
                                        .font(.caption2)
                                        .foregroundStyle(appearance.theme.mutedInk)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(appearance.theme.canvas)
                        .onAppear {
                            if idx >= prefetchIdx && visibleLimit < allMatches.count {
                                visibleLimit = min(allMatches.count, visibleLimit + 30)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Choose Companion"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query)
            .onChange(of: query) { _, _ in
                visibleLimit = 30
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
        }
    }
}
