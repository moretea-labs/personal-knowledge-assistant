import LeafspanShared
import SwiftUI

enum IPadDocumentInspectorAccessPolicy {
    struct ToolbarMenuVisibility: Equatable {
        let unlockTarget: LeafspanDocument?
        let showsPrimaryContentActions: Bool
        let showsSplitManagement: Bool
        let showsInspectorActions: Bool
    }

    static func resolvedInspectorTarget(
        primary: LeafspanDocument,
        inspected: LeafspanDocument?
    ) -> LeafspanDocument {
        inspected ?? primary
    }

    static func canShowDocumentInfoInSwitcher(
        isCurrentContentProtected: Bool,
        isAppLocked: Bool
    ) -> Bool {
        !isCurrentContentProtected && !isAppLocked
    }

    static func canPresentInspector(
        inspectedDocument: LeafspanDocument?,
        isContentProtected: Bool,
        isAppLocked: Bool
    ) -> Bool {
        guard inspectedDocument != nil else { return false }
        return !isContentProtected && !isAppLocked
    }

    static func shouldCloseInspector(
        inspector: LeafspanWorkspaceInspectorMode,
        inspectedDocument: LeafspanDocument?,
        isContentProtected: Bool,
        isAppLocked: Bool
    ) -> Bool {
        guard inspector == .properties || inspector == .relationships else { return false }
        return !canPresentInspector(
            inspectedDocument: inspectedDocument,
            isContentProtected: isContentProtected,
            isAppLocked: isAppLocked
        )
    }

    static func toolbarMenuVisibility(
        primary: LeafspanDocument,
        inspectedDocument: LeafspanDocument?,
        hasEligibleCompanions: Bool,
        isSplit: Bool,
        isPrimaryContentProtected: Bool,
        isInspectorTargetContentProtected: Bool,
        isAppLocked: Bool
    ) -> ToolbarMenuVisibility {
        let inspectorTarget = resolvedInspectorTarget(primary: primary, inspected: inspectedDocument)
        let unlockTarget: LeafspanDocument?
        if isInspectorTargetContentProtected {
            unlockTarget = inspectorTarget
        } else if isPrimaryContentProtected {
            unlockTarget = primary
        } else {
            unlockTarget = nil
        }
        return ToolbarMenuVisibility(
            unlockTarget: unlockTarget,
            showsPrimaryContentActions: !isAppLocked && !isPrimaryContentProtected,
            showsSplitManagement: !isAppLocked && hasEligibleCompanions && (!isPrimaryContentProtected || isSplit),
            showsInspectorActions: canPresentInspector(
                inspectedDocument: inspectorTarget,
                isContentProtected: isInspectorTargetContentProtected,
                isAppLocked: isAppLocked
            )
        )
    }
}

enum IPadDocumentSwitcherControlPolicy {
    static let minimumInteractiveTarget: CGFloat = LeafspanDesignMetrics.minimumInteractiveTarget

    static func isPrimaryRow(_ docID: String, currentID: String) -> Bool {
        docID == currentID
    }

    static func isCompanionRow(
        _ docID: String,
        companionID: String?,
        isSplit: Bool
    ) -> Bool {
        isSplit && companionID == docID
    }

    static func isTabActive(_ tabID: String, activeDocumentID: String?) -> Bool {
        tabID == activeDocumentID
    }

    static func canShowCompanionToggle(
        isPrimary: Bool,
        isCompanion: Bool,
        candidateURL: URL,
        isAppLocked: Bool,
        protectedPaths: Set<String>
    ) -> Bool {
        guard !isPrimary else { return false }
        if isCompanion { return true }
        return IPadLockedNotePrivacyPolicy.canOpenCompanion(
            targetURL: candidateURL,
            isAppLocked: isAppLocked,
            protectedPaths: protectedPaths
        )
    }

    static func canShowOpenInSplitMenuAction(
        tabID: String,
        activeDocumentID: String?,
        tabURL: URL,
        isAppLocked: Bool,
        protectedPaths: Set<String>
    ) -> Bool {
        guard tabID != activeDocumentID else { return false }
        return IPadLockedNotePrivacyPolicy.canOpenCompanion(
            targetURL: tabURL,
            isAppLocked: isAppLocked,
            protectedPaths: protectedPaths
        )
    }
}

struct IPadDocumentSwitcherPopoverView: View {
    let current: LeafspanDocument
    var canInspectCurrent: Bool = true
    let onSelectPrimary: (LeafspanDocument) -> Void
    let onFollowUp: (IPadDocumentSwitcherFollowUp) -> Void

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    var body: some View {
        let openList = workspace.openTabs
        let openIDs = Set(openList.map(\.id))
        let recentOnly = workspace.recentDocuments.filter { !openIDs.contains($0.id) }.prefix(8)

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
                                switcherRow(doc: doc)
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
                                switcherRow(doc: doc)
                            }
                        }
                    }
                }
                .padding(12)
            }

            Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)

            HStack(spacing: 10) {
                Button {
                    onFollowUp(.quickOpen)
                } label: {
                    Label(String(localized: "Quick Open"), systemImage: "magnifyingglass")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance.theme.surface))
                        .frame(minHeight: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("leafspan.documentSwitcher.quickOpen")

                Spacer(minLength: 0)

                if canInspectCurrent {
                    Button {
                        onFollowUp(.documentInfo)
                    } label: {
                        Label(String(localized: "Document Info"), systemImage: "info.circle")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .padding(.horizontal, 6)
                            .frame(minHeight: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("leafspan.documentSwitcher.documentInfo")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .adaptivePopoverFrame(width: 320, height: 390)
        .background(appearance.theme.canvas)
    }

    private func switcherRow(doc: LeafspanDocument) -> some View {
        let isPrimary = IPadDocumentSwitcherControlPolicy.isPrimaryRow(doc.id, currentID: current.id)
        let isCompanion = IPadDocumentSwitcherControlPolicy.isCompanionRow(
            doc.id,
            companionID: foundation.interaction.companionDocumentID,
            isSplit: foundation.isSplit
        )
        return HStack(spacing: 8) {
            Button {
                onSelectPrimary(doc)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: doc.kind.iPadSymbolName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(doc.kind.iPadTint(theme: appearance.theme))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(doc.name)
                                .font(.subheadline.weight(isPrimary ? .semibold : .regular))
                                .foregroundStyle(appearance.theme.ink)
                                .lineLimit(1)
                            if appLock.isNoteLocked(doc.url) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(appearance.theme.accent)
                                    .accessibilityLabel(String(localized: "Locked"))
                            }
                        }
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
                .frame(
                    maxWidth: .infinity,
                    minHeight: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget,
                    alignment: .leading
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPrimary ? [.isButton, .isSelected] : [.isButton])
            .accessibilityRemoveTraits(isPrimary ? [] : .isSelected)

            if IPadDocumentSwitcherControlPolicy.canShowCompanionToggle(
                isPrimary: isPrimary,
                isCompanion: isCompanion,
                candidateURL: doc.url,
                isAppLocked: appLock.isLocked,
                protectedPaths: appLock.contentProtectedNotePaths
            ) {
                Button {
                    onFollowUp(isCompanion ? .clearCompanion : .setCompanion(doc))
                } label: {
                    Image(systemName: isCompanion ? "xmark.rectangle" : "rectangle.split.2x1")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isCompanion ? appearance.theme.accent : appearance.theme.secondaryInk)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isCompanion ? appearance.theme.selectionFill : appearance.theme.surface)
                        )
                        .frame(
                            minWidth: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget,
                            minHeight: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isCompanion
                        ? String(localized: "Close Companion")
                        : String(localized: "Set as Companion")
                )
                .accessibilityAddTraits(isCompanion ? [.isButton, .isSelected] : [.isButton])
                .accessibilityRemoveTraits(isCompanion ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.documentSwitcher.setCompanion.\(doc.url.lastPathComponent)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isPrimary ? appearance.theme.selectionFill : Color.clear)
        )
    }
}

struct IPadOpenTabsStrip: View {
    let activeDocumentID: String?
    let onOpenInSplit: (LeafspanDocument) -> Void

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(workspace.openTabs) { tab in
                    openTabChip(for: tab)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 1)
        }
        .background(appearance.theme.sidebarCanvas.opacity(0.95))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.theme.hairline)
                .frame(height: 0.5)
        }
    }

    private func openTabChip(for tab: LeafspanDocument) -> some View {
        let isActive = IPadDocumentSwitcherControlPolicy.isTabActive(tab.id, activeDocumentID: activeDocumentID)
        let isCompanion = IPadDocumentSwitcherControlPolicy.isCompanionRow(
            tab.id,
            companionID: foundation.interaction.companionDocumentID,
            isSplit: foundation.isSplit
        )
        return HStack(spacing: 0) {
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
                    if isCompanion {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .accessibilityLabel(String(localized: "Split View"))
                    }
                    if appLock.isNoteLocked(tab.url) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .accessibilityLabel(String(localized: "Locked"))
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(minHeight: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : [.isButton])
            .accessibilityRemoveTraits(isActive ? [] : .isSelected)
            .accessibilityIdentifier("leafspan.document.tab.select.\(tab.url.lastPathComponent)")

            Button {
                closeTab(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(appearance.theme.mutedInk)
                    .frame(width: 24, height: 24)
                    .frame(
                        minWidth: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget,
                        minHeight: IPadDocumentSwitcherControlPolicy.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Close Tab"))
            .accessibilityHint(tab.name)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("leafspan.document.tab.close.\(tab.id)")
        }
        .background(
            Capsule(style: .continuous)
                .fill(isActive ? appearance.theme.canvas : appearance.theme.surface.opacity(0.65))
                .padding(.vertical, 5)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder((isActive || isCompanion) ? appearance.theme.accent.opacity(isActive ? 0.35 : 0.25) : appearance.theme.hairline, lineWidth: 0.75)
                .padding(.vertical, 5)
        )
        .hoverEffect(.highlight)
        .contextMenu {
            openTabChipContextMenu(for: tab)
        }
    }

    @ViewBuilder
    private func openTabChipContextMenu(for tab: LeafspanDocument) -> some View {
        if IPadDocumentSwitcherControlPolicy.canShowOpenInSplitMenuAction(
            tabID: tab.id,
            activeDocumentID: activeDocumentID,
            tabURL: tab.url,
            isAppLocked: appLock.isLocked,
            protectedPaths: appLock.contentProtectedNotePaths
        ) {
            Button {
                onOpenInSplit(tab)
            } label: {
                Label(String(localized: "Open in Split View"), systemImage: "rectangle.split.2x1")
            }
        }
        Button {
            closeTab(tab)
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

    private func closeTab(_ tab: LeafspanDocument) {
        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
            if foundation.interaction.companionDocumentID == tab.id {
                foundation.activateCompanion(nil)
            }
            workspace.closeTab(tab)
        }
    }
}

struct IPadDocumentToolbarMenu: View {
    let document: LeafspanDocument
    var inspectedDocument: LeafspanDocument? = nil
    let companionDocument: LeafspanDocument?
    let hasEligibleCompanions: Bool
    let documentCommands: IPadDocumentCommandActions?
    @Binding var isChoosingCompanion: Bool
    @Binding var isPDFStudyNoteActive: Bool
    @Binding var showingProPaywall: Bool
    @Binding var showsMarkdownExportSheet: Bool
    @Binding var showsAppearancePopover: Bool
    let onSwapPanes: (LeafspanDocument, LeafspanDocument) -> Void

    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var menuVisibility: IPadDocumentInspectorAccessPolicy.ToolbarMenuVisibility {
        let inspectorTarget = IPadDocumentInspectorAccessPolicy.resolvedInspectorTarget(
            primary: document,
            inspected: inspectedDocument
        )
        return IPadDocumentInspectorAccessPolicy.toolbarMenuVisibility(
            primary: document,
            inspectedDocument: inspectedDocument,
            hasEligibleCompanions: hasEligibleCompanions,
            isSplit: foundation.isSplit,
            isPrimaryContentProtected: appLock.isNoteContentProtected(document.url),
            isInspectorTargetContentProtected: appLock.isNoteContentProtected(inspectorTarget.url),
            isAppLocked: appLock.isLocked
        )
    }

    var body: some View {
        let visibility = menuVisibility
        Menu {
            if let unlockTarget = visibility.unlockTarget {
                Button {
                    Task { await appLock.unlockNote(at: unlockTarget.url, title: unlockTarget.name) }
                } label: {
                    Label(
                        String(format: String(localized: "Unlock with %@"), appLock.biometryKind.displayName),
                        systemImage: appLock.biometryKind.systemImage
                    )
                }
                Divider()
            }

            if visibility.showsPrimaryContentActions,
               document.kind == .markdown,
               let commands = documentCommands {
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

            if visibility.showsSplitManagement {
                splitManagementMenuItems
                Divider()
            }

            if visibility.showsInspectorActions {
                inspectorMenuItems
            }

            if visibility.showsPrimaryContentActions {
                primaryExportAndShareMenuItems
                Divider()
            } else if visibility.showsInspectorActions {
                Divider()
            }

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

    @ViewBuilder
    private var splitManagementMenuItems: some View {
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
                    onSwapPanes(document, compDoc)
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
    }

    @ViewBuilder
    private var inspectorMenuItems: some View {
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
    }

    @ViewBuilder
    private var primaryExportAndShareMenuItems: some View {
        if document.kind == .markdown {
            Button {
                showsMarkdownExportSheet = true
            } label: {
                Label(String(localized: "Export & Print…"), systemImage: "printer")
            }
            .accessibilityIdentifier("leafspan.host.markdownExport")
        }

        Button {
            IPadLockedNotePrivacyPolicy.performProtectedShare(
                for: document,
                workspace: workspace,
                appLock: appLock
            ) { url in
                platform.share(url: url)
            }
        } label: {
            Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
        }
    }
}

struct IPadClampedTitleWidthLayout: Layout {
    let minFloor: CGFloat
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(.unspecified)
        let width = IPadDocumentHostChromePolicy.clampedTitleWidth(
            idealWidth: ideal.width,
            proposedWidth: proposal.width,
            minFloor: minFloor,
            maxWidth: maxWidth
        )
        return CGSize(width: width, height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}
