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
                    onFollowUp(.setCompanion(doc))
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
