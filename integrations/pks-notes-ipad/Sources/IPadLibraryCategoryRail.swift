import LeafspanShared
import SwiftUI

struct IPadLibraryCategoryRail: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases

    let selectedSection: IPadLibrarySection
    let selectedTag: String?
    let isSearchActive: Bool
    @Binding var showsAppearancePopover: Bool
    let onSelectSection: (IPadLibrarySection) -> Void
    let onSelectTag: (String) -> Void
    let onShowProPaywall: () -> Void
    var onShowFeatureGuide: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(appearance.theme.accent)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(appearance.theme.selectionFill))

                VStack(alignment: .leading, spacing: 1) {
                    Text(workspace.root?.lastPathComponent ?? "Leafspan")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(1)
                    Text("\(workspace.flattenedOpenableDocuments.count) \(String(localized: "Items"))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                Spacer(minLength: 4)
                Button { platform.requestWorkspacePicker() } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Switch Workspace…"))
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 16)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    railSection(title: String(localized: "Library"), sections: IPadLibrarySection.primarySections)
                    railSection(title: String(localized: "Types"), sections: IPadLibrarySection.typeSections)
                    if !workspace.tagIndex.tags.isEmpty {
                        railTagsSection(tags: Array(workspace.tagIndex.tags.prefix(16)))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }

            Spacer(minLength: 0)
            Rectangle().fill(appearance.theme.hairline).frame(height: 0.5)

            if let onShowFeatureGuide {
                Button {
                    onShowFeatureGuide()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(appearance.theme.secondaryInk)
                        Text(String(localized: "Feature Guide"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appearance.theme.ink)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }

            Button {
                onShowProPaywall()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: purchases.unlocked ? "checkmark.seal.fill" : "sparkles")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(purchases.unlocked ? Color.green : appearance.theme.accent)
                    Text(purchases.unlocked ? String(localized: "Pro Unlocked") : String(localized: "Leafspan Pro"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                    Spacer(minLength: 4)
                    if purchases.shouldShowProBadge(for: .mindMap) {
                        LeafspanProBadge(compact: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(appearance.theme.accent.opacity(purchases.unlocked ? 0.06 : 0.10))
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .accessibilityIdentifier("leafspan.library.proButton")

            HStack(spacing: 8) {
                Button { platform.requestQuickOpen() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                        Text(String(localized: "Quick Open")).font(.caption.weight(.medium))
                    }
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance.theme.canvas.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.quickOpen")

                Button { workspace.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Refresh"))

                Button { showsAppearancePopover.toggle() } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Appearance"))
                .popover(isPresented: $showsAppearancePopover) {
                    IPadAppearancePopover()
                        .environmentObject(appearance)
                        .environmentObject(platform)
                }

                Button { platform.requestSettings() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Settings"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func railSection(title: String, sections: [IPadLibrarySection]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(appearance.theme.mutedInk)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(sections) { section in
                let isSelected = selectedSection == section && selectedTag == nil && !isSearchActive
                let count = countForSection(section)
                Button {
                    onSelectSection(section)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbolName)
                            .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: 20, alignment: .center)
                        Text(section.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.ink.opacity(0.84))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(minHeight: 38, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? appearance.theme.selectionFill : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func railTagsSection(tags: [LeafspanTagSummary]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "Tags"))
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(appearance.theme.mutedInk)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(tags) { summary in
                let isSelected = selectedTag == summary.name && !isSearchActive
                Button {
                    onSelectTag(summary.name)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "number")
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(width: 20, alignment: .center)
                        Text(summary.name)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? appearance.theme.ink : appearance.theme.ink.opacity(0.84))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(summary.documentCount)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minHeight: 36, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isSelected ? appearance.theme.selectionFill : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func countForSection(_ section: IPadLibrarySection) -> Int {
        switch section {
        case .all: workspace.sectionCounts.all
        case .recent: workspace.recentDocuments.count
        case .favorites: workspace.favoriteDocuments.count
        case .shortNotes: workspace.shortNoteDocuments.count
        case .notes: workspace.sectionCounts.markdown
        case .handwritten: workspace.sectionCounts.handwritten
        case .pdfs: workspace.sectionCounts.pdfs
        case .mindMaps: workspace.sectionCounts.mindMaps
        }
    }
}
