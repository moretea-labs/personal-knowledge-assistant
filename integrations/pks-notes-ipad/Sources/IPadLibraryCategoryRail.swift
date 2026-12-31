import LeafspanShared
import SwiftUI

struct IPadLibraryCategoryRail: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var purchases: LeafspanProPurchases

    let selectedSection: IPadLibrarySection
    let selectedTag: String?
    var selectedFrontmatterFilter: LeafspanFrontmatterFilter? = nil
    let isSearchActive: Bool
    @Binding var showsAppearancePopover: Bool
    let onSelectSection: (IPadLibrarySection) -> Void
    let onSelectTag: (String) -> Void
    var onShowAllTags: (() -> Void)? = nil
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
                }
                Spacer(minLength: 4)
                Button { platform.requestWorkspacePicker() } label: {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(
                            minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                            minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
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
                    if !workspace.tagIndex.tags.isEmpty || !workspace.tagIndex.frontmatterKeys.isEmpty {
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

            HStack(spacing: 4) {
                Button { platform.requestQuickOpen() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12.5, weight: .medium))
                        Text(String(localized: "Quick Open"))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(appearance.theme.secondaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance.theme.canvas.opacity(0.8)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.quickOpen")

                Spacer(minLength: 0)

                Button { workspace.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Refresh"))

                Button { showsAppearancePopover.toggle() } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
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
                        .frame(minWidth: 34, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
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
                let isSelected = IPadLibraryFeedControlsPolicy.isSectionActive(
                    section,
                    selectedSection: selectedSection,
                    selectedTag: selectedTag,
                    selectedFrontmatterFilter: selectedFrontmatterFilter,
                    isSearchActive: isSearchActive
                )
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

    static func shouldShowAllTagsHeaderButton(
        hasTagsOrFrontmatter: Bool,
        hasAction: Bool
    ) -> Bool {
        hasTagsOrFrontmatter && hasAction
    }

    static func shouldShowAllTagsFooterButton(
        tagCount: Int,
        hasFrontmatterKeys: Bool,
        hasAction: Bool
    ) -> Bool {
        hasAction && (tagCount > 16 || hasFrontmatterKeys)
    }

    private func railTagsSection(tags: [LeafspanTagSummary]) -> some View {
        let hasTagsOrFrontmatter = !workspace.tagIndex.tags.isEmpty || !workspace.tagIndex.frontmatterKeys.isEmpty
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(String(localized: "Tags"))
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(appearance.theme.mutedInk)
                Spacer(minLength: 4)
                if Self.shouldShowAllTagsHeaderButton(
                    hasTagsOrFrontmatter: hasTagsOrFrontmatter,
                    hasAction: onShowAllTags != nil
                ), let onShowAllTags {
                    Button(action: onShowAllTags) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(selectedFrontmatterFilter != nil ? appearance.theme.accent : appearance.theme.secondaryInk)
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "All Tags & Properties…"))
                    .accessibilityIdentifier("leafspan.library.allTagsHeaderButton")
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)

            if let fm = selectedFrontmatterFilter, !isSearchActive, let onShowAllTags {
                Button(action: onShowAllTags) {
                    HStack(spacing: 8) {
                        Image(systemName: "tag.square")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(appearance.theme.accent)
                            .frame(width: 20, alignment: .center)
                        Text(IPadLibraryFeedControlsPolicy.frontmatterDisplayLabel(fm))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minHeight: 36, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(appearance.theme.selectionFill))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            ForEach(tags) { summary in
                railTagRow(summary)
            }

            if Self.shouldShowAllTagsFooterButton(
                tagCount: workspace.tagIndex.tags.count,
                hasFrontmatterKeys: !workspace.tagIndex.frontmatterKeys.isEmpty,
                hasAction: onShowAllTags != nil
            ), let onShowAllTags {
                Button(action: onShowAllTags) {
                    HStack(spacing: 10) {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(appearance.theme.accent)
                            .frame(width: 20, alignment: .center)
                        Text(String(localized: "All Tags & Properties…"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appearance.theme.accent)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.library.allTagsButton")
            }
        }
    }

    private func railTagRow(_ summary: LeafspanTagSummary) -> some View {
        let isSelected = selectedTag == summary.name && !isSearchActive
        return Button {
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
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(appearance.theme.mutedInk)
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

/// Full searchable tag hierarchy & YAML frontmatter property filter sheet for iPadOS / iPhone.
/// Eliminates the 16/20 tag truncation cap and exposes nested `#parent/child` trees and frontmatter filters.
struct IPadAllTagsSheet: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    let selectedTag: String?
    let selectedFrontmatterFilter: LeafspanFrontmatterFilter?
    let onSelectTag: (String) -> Void
    let onSelectFrontmatter: (LeafspanFrontmatterFilter) -> Void
    var isNoteProtected: (URL) -> Bool = { _ in false }
    var onVaultTagMutated: ((LeafspanVaultTagOperation, LeafspanVaultTagMutationReport, String) -> Void)? = nil

    @State private var searchQuery = ""
    @State private var collapsedIDs: Set<String> = []
    @State private var isMutatingTag = false
    @State private var mutationFeedback: String?
    @State private var mutationFeedbackIsError = false
    @State private var pendingRenameNode: LeafspanTagTreeNode?
    @State private var renameTargetText = ""
    @State private var pendingMergeNode: LeafspanTagTreeNode?
    @State private var mergeTargetText = ""
    @State private var pendingDeleteNode: LeafspanTagTreeNode?

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var flattenedTree: [LeafspanTagTreeNode] {
        let roots = workspace.tagIndex.tagTree(matching: trimmedQuery.isEmpty ? nil : trimmedQuery)
        let forceExpand = !trimmedQuery.isEmpty
        var result: [LeafspanTagTreeNode] = []
        func visit(_ nodes: [LeafspanTagTreeNode]) {
            for node in nodes {
                result.append(node)
                if !node.children.isEmpty && (forceExpand || !collapsedIDs.contains(node.id)) {
                    visit(node.children)
                }
            }
        }
        visit(roots)
        return result
    }

    private var filteredProperties: [LeafspanFrontmatterKeySummary] {
        let all = workspace.tagIndex.frontmatterKeySummaries()
        guard !trimmedQuery.isEmpty else { return all }
        return all.filter { summary in
            summary.key.localizedCaseInsensitiveContains(trimmedQuery)
                || summary.sampleValues.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if isMutatingTag {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(String(localized: "Updating tags…"))
                                .font(.subheadline)
                                .foregroundStyle(appearance.theme.secondaryInk)
                        }
                    }
                } else if let feedback = mutationFeedback {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: mutationFeedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(mutationFeedbackIsError ? Color.orange : appearance.theme.accent)
                            Text(feedback)
                                .font(.subheadline)
                                .foregroundStyle(appearance.theme.ink)
                            Spacer(minLength: 4)
                            Button {
                                mutationFeedback = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(appearance.theme.mutedInk)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !filteredProperties.isEmpty {
                    Section(String(localized: "Properties")) {
                        ForEach(filteredProperties) { prop in
                            VStack(alignment: .leading, spacing: 8) {
                                let keyFilter = LeafspanFrontmatterFilter(key: prop.key, value: nil)
                                let isKeyActive = selectedFrontmatterFilter == keyFilter
                                Button {
                                    onSelectFrontmatter(keyFilter)
                                } label: {
                                    HStack {
                                        Label(prop.key, systemImage: "tag.square")
                                            .font(.subheadline.weight(isKeyActive ? .semibold : .medium))
                                            .foregroundStyle(isKeyActive ? appearance.theme.accent : appearance.theme.ink)
                                        Spacer()
                                        Text("\(prop.documentCount)")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(appearance.theme.mutedInk)
                                        if isKeyActive {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.accent)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                if !prop.sampleValues.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(prop.sampleValues, id: \.self) { val in
                                                let valFilter = LeafspanFrontmatterFilter(key: prop.key, value: val)
                                                let active = selectedFrontmatterFilter == valFilter
                                                Button {
                                                    onSelectFrontmatter(valFilter)
                                                } label: {
                                                    Text(val)
                                                        .font(.caption.weight(active ? .semibold : .regular))
                                                        .foregroundStyle(active ? Color.white : appearance.theme.secondaryInk)
                                                        .padding(.horizontal, 9)
                                                        .padding(.vertical, 4)
                                                        .background(
                                                            Capsule(style: .continuous)
                                                                .fill(active ? appearance.theme.accent : appearance.theme.surface)
                                                        )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if !flattenedTree.isEmpty {
                    Section(String(localized: "Tags")) {
                        ForEach(flattenedTree) { node in
                            let isSelected = selectedTag?.lowercased() == node.id
                            let hasChildren = !node.children.isEmpty
                            let isExpanded = !collapsedIDs.contains(node.id)
                            HStack(spacing: 8) {
                                if hasChildren {
                                    Button {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            if collapsedIDs.contains(node.id) {
                                                collapsedIDs.remove(node.id)
                                            } else {
                                                collapsedIDs.insert(node.id)
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(appearance.theme.mutedInk)
                                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                            .frame(width: 24, height: 24)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Color.clear.frame(width: 24, height: 1)
                                }

                                Button {
                                    onSelectTag(node.fullPath)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: hasChildren ? "number.square" : "number")
                                            .font(.subheadline)
                                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.secondaryInk)
                                        Text(node.segment)
                                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.ink)
                                        Spacer()
                                        Text("\(node.documentCount)")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(appearance.theme.mutedInk)
                                        if isSelected {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(appearance.theme.accent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.leading, CGFloat(min(node.depth, 5)) * 16)
                            .contextMenu {
                                Button {
                                    renameTargetText = node.fullPath
                                    pendingRenameNode = node
                                } label: {
                                    Label(String(localized: "Rename Tag…"), systemImage: "pencil")
                                }
                                .disabled(isMutatingTag || workspace.root == nil)

                                Button {
                                    mergeTargetText = ""
                                    pendingMergeNode = node
                                } label: {
                                    Label(String(localized: "Merge Tag Into…"), systemImage: "arrow.triangle.merge")
                                }
                                .disabled(isMutatingTag || workspace.root == nil)

                                Divider()

                                Button(role: .destructive) {
                                    pendingDeleteNode = node
                                } label: {
                                    Label(String(localized: "Delete Tag from Vault"), systemImage: "trash")
                                }
                                .disabled(isMutatingTag || workspace.root == nil)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingDeleteNode = node
                                } label: {
                                    Label(String(localized: "Delete"), systemImage: "trash")
                                }
                                .disabled(isMutatingTag || workspace.root == nil)

                                Button {
                                    renameTargetText = node.fullPath
                                    pendingRenameNode = node
                                } label: {
                                    Label(String(localized: "Rename"), systemImage: "pencil")
                                }
                                .tint(appearance.theme.accent)
                                .disabled(isMutatingTag || workspace.root == nil)
                            }
                        }
                    }
                }

                if flattenedTree.isEmpty && filteredProperties.isEmpty {
                    Text(String(localized: "No matching tags or properties."))
                        .font(.subheadline)
                        .foregroundStyle(appearance.theme.secondaryInk)
                }
            }
            .searchable(text: $searchQuery, prompt: String(localized: "Search tags or properties…"))
            .navigationTitle(String(localized: "All Tags & Properties"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                }
            }
            .alert(
                String(localized: "Rename Tag"),
                isPresented: Binding(
                    get: { pendingRenameNode != nil },
                    set: { if !$0 { pendingRenameNode = nil } }
                )
            ) {
                TextField(String(localized: "New tag name"), text: $renameTargetText)
                Button(String(localized: "Cancel"), role: .cancel) {
                    pendingRenameNode = nil
                }
                Button(String(localized: "Rename")) {
                    if let node = pendingRenameNode {
                        let target = renameTargetText
                        pendingRenameNode = nil
                        runVaultTagMutation(
                            .rename(from: node.fullPath, to: target, includeChildren: !node.children.isEmpty),
                            sourceTag: node.fullPath
                        )
                    }
                }
                .disabled(renameTargetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                if let node = pendingRenameNode {
                    Text(String(
                        format: String(localized: "Rename #%@ across %d note(s) in this workspace."),
                        node.fullPath,
                        node.documentCount
                    ))
                }
            }
            .alert(
                String(localized: "Merge Tag"),
                isPresented: Binding(
                    get: { pendingMergeNode != nil },
                    set: { if !$0 { pendingMergeNode = nil } }
                )
            ) {
                TextField(String(localized: "Target tag name"), text: $mergeTargetText)
                Button(String(localized: "Cancel"), role: .cancel) {
                    pendingMergeNode = nil
                }
                Button(String(localized: "Merge")) {
                    if let node = pendingMergeNode {
                        let target = mergeTargetText
                        pendingMergeNode = nil
                        runVaultTagMutation(
                            .merge(from: node.fullPath, into: target, includeChildren: !node.children.isEmpty),
                            sourceTag: node.fullPath
                        )
                    }
                }
                .disabled(mergeTargetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                if let node = pendingMergeNode {
                    Text(String(
                        format: String(localized: "Merge #%@ into another tag across %d note(s). Duplicate tags are cleaned automatically."),
                        node.fullPath,
                        node.documentCount
                    ))
                }
            }
            .alert(
                String(localized: "Delete Tag from Vault?"),
                isPresented: Binding(
                    get: { pendingDeleteNode != nil },
                    set: { if !$0 { pendingDeleteNode = nil } }
                )
            ) {
                Button(String(localized: "Cancel"), role: .cancel) {
                    pendingDeleteNode = nil
                }
                Button(String(localized: "Delete"), role: .destructive) {
                    if let node = pendingDeleteNode {
                        pendingDeleteNode = nil
                        runVaultTagMutation(
                            .delete(tag: node.fullPath, includeChildren: !node.children.isEmpty),
                            sourceTag: node.fullPath
                        )
                    }
                }
            } message: {
                if let node = pendingDeleteNode {
                    Text(String(
                        format: String(localized: "Remove #%@ from YAML frontmatter and inline text in %d note(s). This writes directly to your Markdown files."),
                        node.fullPath,
                        node.documentCount
                    ))
                }
            }
        }
    }

    private func runVaultTagMutation(
        _ operation: LeafspanVaultTagOperation,
        sourceTag: String
    ) {
        guard let capturedRoot = workspace.root, !isMutatingTag else { return }
        isMutatingTag = true
        mutationFeedback = nil
        mutationFeedbackIsError = false
        let candidateURLs = workspace.tagIndex.paths(matchingTag: sourceTag, includeChildren: true)
            .sorted()
            .map { URL(fileURLWithPath: $0).standardizedFileURL }
        let studyLanguage = LeafspanStudyLanguage.resolve(locale: locale)

        Task {
            let report = await IPadVaultTagMutationRunner.run(
                operation: operation,
                expectedRoot: capturedRoot,
                candidateURLs: candidateURLs,
                currentRoot: { workspace.root },
                isContentProtected: isNoteProtected
            )

            guard let report,
                  !Task.isCancelled,
                  LeafspanWorkspacePathUtilities.isSamePath(workspace.root, capturedRoot) else {
                isMutatingTag = false
                return
            }

            let summary = report.summary(language: studyLanguage)
            mutationFeedback = summary
            mutationFeedbackIsError = report.hasWarnings
            isMutatingTag = false

            workspace.refresh()
            onVaultTagMutated?(operation, report, summary)
        }
    }
}


enum IPadFrontmatterFilterMatcher {
    @MainActor
    static func documents(
        matching filter: LeafspanFrontmatterFilter,
        in workspace: IPadWorkspaceCoordinator,
        protectedPaths: Set<String>
    ) -> [LeafspanDocument] {
        let matchedPaths = workspace.tagIndex.paths(matchingFrontmatter: filter)
        guard !matchedPaths.isEmpty else { return [] }
        return workspace.markdownDocuments.filter {
            let path = $0.url.standardizedFileURL.path
            return matchedPaths.contains(path)
                && !IPadLockedNotePrivacyPolicy.isProtectedURL($0.url, protectedPaths: protectedPaths)
        }
    }
}
