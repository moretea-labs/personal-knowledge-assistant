import LeafspanShared
import SwiftUI

struct IPadDocumentSwitcherPopoverView: View {
    let current: LeafspanDocument
    let onSelectPrimary: (LeafspanDocument) -> Void
    let onFollowUp: (IPadDocumentSwitcherFollowUp) -> Void

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore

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
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.documentSwitcher.quickOpen")

                Spacer(minLength: 0)

                Button {
                    onFollowUp(.documentInfo)
                } label: {
                    Label(String(localized: "Document Info"), systemImage: "info.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.documentSwitcher.documentInfo")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .adaptivePopoverFrame(width: 320, height: 390)
        .background(appearance.theme.canvas)
    }

    private func switcherRow(doc: LeafspanDocument) -> some View {
        let isPrimary = doc.id == current.id
        let isCompanion = foundation.interaction.companionDocumentID == doc.id && foundation.isSplit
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

            if !isPrimary {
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
                            minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isCompanion
                        ? String(localized: "Close Companion")
                        : String(localized: "Set as Companion")
                )
                .accessibilityIdentifier("leafspan.documentSwitcher.setCompanion.\(doc.url.lastPathComponent)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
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

    var body: some View {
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
        let isActive = tab.id == activeDocumentID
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
                closeTab(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(appearance.theme.mutedInk)
                    .frame(minWidth: 32, minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Close Tab"))
            .accessibilityIdentifier("leafspan.document.tab.close.\(tab.id)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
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
        if tab.id != activeDocumentID {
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
