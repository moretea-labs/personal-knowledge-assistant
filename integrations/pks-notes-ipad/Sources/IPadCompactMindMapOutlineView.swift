import LeafspanShared
import SwiftUI

enum IPadCompactMindMapDisplayMode: String, CaseIterable {
    case outline
    case canvas
}

enum IPadCompactMindMapHeaderPolicy {
    static func shouldShowOutlineUndoControls(
        displayModeIsOutline: Bool,
        canUndo: Bool,
        canRedo: Bool
    ) -> Bool {
        displayModeIsOutline && (canUndo || canRedo)
    }

    static var minimumControlTarget: CGFloat {
        LeafspanDesignMetrics.minimumInteractiveTarget
    }
}

struct IPadCompactMindMapHeaderBar: View {
    @Binding var displayMode: IPadCompactMindMapDisplayMode
    let theme: IPadActiveTheme
    let canUndo: Bool
    let canRedo: Bool
    var showsExportButton: Bool = false
    var isExporting: Bool = false
    var isExportDisabled: Bool = false
    let onUndo: () -> Void
    let onRedo: () -> Void
    var onExport: ((IPadMindMapExportFormat) -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Picker(String(localized: "Mind Map View"), selection: $displayMode) {
                Text(String(localized: "Outline")).tag(IPadCompactMindMapDisplayMode.outline)
                Text(String(localized: "Canvas")).tag(IPadCompactMindMapDisplayMode.canvas)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("leafspan.mindmap.compactModePicker")

            if IPadCompactMindMapHeaderPolicy.shouldShowOutlineUndoControls(
                displayModeIsOutline: displayMode == .outline,
                canUndo: canUndo,
                canRedo: canRedo
            ) {
                IPadCompactMindMapUndoControls(
                    theme: theme,
                    canUndo: canUndo,
                    canRedo: canRedo,
                    onUndo: onUndo,
                    onRedo: onRedo
                )
            }

            if showsExportButton, let onExport {
                IPadMindMapExportMenuButton(
                    isExporting: isExporting,
                    isDisabled: isExportDisabled,
                    accessibilityID: "leafspan.mindmap.outline.export",
                    minimumTargetSize: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                    onExport: onExport
                )
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(theme.hairline, lineWidth: 0.75)
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(theme.sidebarCanvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.hairline)
                .frame(height: 0.5)
        }
    }
}

struct IPadCompactMindMapUndoControls: View {
    let theme: IPadActiveTheme
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .frame(
                        width: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                        height: IPadCompactMindMapHeaderPolicy.minimumControlTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canUndo)
            .foregroundStyle(canUndo ? theme.ink : theme.mutedInk)
            .accessibilityLabel(String(localized: "Undo"))
            .accessibilityIdentifier("leafspan.mindmap.outline.undo")

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
                    .frame(
                        width: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                        height: IPadCompactMindMapHeaderPolicy.minimumControlTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canRedo)
            .foregroundStyle(canRedo ? theme.ink : theme.mutedInk)
            .accessibilityLabel(String(localized: "Redo"))
            .accessibilityIdentifier("leafspan.mindmap.outline.redo")
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 0.75)
        )
    }
}

/// Compact iPhone outline-first Mind Map view (`IOS-PHONE-03`).
///
/// Renders the canonical `LeafspanMindMapNode` hierarchy with single-hand 44pt
/// targets, fold/unfold disclosure, and inline node actions so editing on a
/// 6.1"/6.7" screen never requires precision pan/zoom.
struct IPadCompactMindMapOutlineView: View {
    let nodes: [LeafspanMindMapNode]
    var presentationsByID: [Int: LeafspanMindMapNodePresentation] = [:]
    @Binding var selectedID: Int?
    @Binding var collapsed: Set<Int>
    let theme: IPadActiveTheme
    let selectedAvailability: LeafspanMindMapActionAvailability
    let canDeleteSelectedBranch: Bool
    let onSelectNode: (Int) -> Void
    let onToggleCollapse: (Int) -> Void
    var onOpenLink: ((URL) -> Void)? = nil
    let onAddChild: () -> Void
    let onAddSibling: () -> Void
    let onBeginRename: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onPromote: () -> Void
    let onDemote: () -> Void
    let onDeleteLeaf: () -> Void
    let onRequestBranchDeletion: () -> Void

    private var visibleNodes: [LeafspanMindMapNode] {
        LeafspanMindMapProjection.visibleNodes(in: nodes, collapsed: collapsed)
    }

    var body: some View {
        let parentIDs = LeafspanMindMapProjection.parentIDs(in: nodes)
        List {
            ForEach(visibleNodes) { node in
                let isSelected = selectedID == node.id
                let hasChildren = parentIDs.contains(node.id)
                let isCollapsed = collapsed.contains(node.id)
                let presentation = presentationsByID[node.id] ?? LeafspanMindMapNodePresentation.parse(node.title)
                HStack(spacing: 6) {
                    if hasChildren {
                        Button {
                            onToggleCollapse(node.id)
                        } label: {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(
                                    width: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                                    height: IPadCompactMindMapHeaderPolicy.minimumControlTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isCollapsed ? String(localized: "Expand") : String(localized: "Collapse"))
                        .accessibilityIdentifier("leafspan.mindmap.outline.toggle.\(node.id)")
                    } else {
                        Circle()
                            .fill(node.depth == 0 ? theme.accent : Color.secondary.opacity(0.45))
                            .frame(width: 6, height: 6)
                            .frame(width: 24, height: IPadCompactMindMapHeaderPolicy.minimumControlTarget)
                    }

                    Button {
                        onSelectNode(node.id)
                    } label: {
                        Text(presentation.title)
                            .font(node.depth == 0 ? .headline : .body)
                            .foregroundStyle(isSelected ? theme.accent : theme.ink)
                            .frame(
                                maxWidth: .infinity,
                                minHeight: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                                alignment: .leading
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.mindmap.outline.node.\(node.id)")

                    if !presentation.links.isEmpty, onOpenLink != nil {
                        outlineLinkAccessory(for: presentation, nodeID: node.id)
                    }

                    if isSelected {
                        Menu {
                            Button(action: onAddChild) {
                                Label(String(localized: "Add Child"), systemImage: "plus.square.on.square")
                            }
                            .accessibilityIdentifier("leafspan.mindmap.outline.addChild")

                            Button(action: onAddSibling) {
                                Label(String(localized: "Add Sibling"), systemImage: "plus")
                            }
                            .accessibilityIdentifier("leafspan.mindmap.outline.addSibling")

                            Button(action: onBeginRename) {
                                Label(String(localized: "Rename"), systemImage: "pencil")
                            }
                            .accessibilityIdentifier("leafspan.mindmap.outline.rename")

                            Divider()

                            Button(action: onMoveUp) {
                                Label(String(localized: "Move Up"), systemImage: "arrow.up")
                            }
                            .disabled(!selectedAvailability.canMoveUp)
                            .accessibilityIdentifier("leafspan.mindmap.outline.moveUp")

                            Button(action: onMoveDown) {
                                Label(String(localized: "Move Down"), systemImage: "arrow.down")
                            }
                            .disabled(!selectedAvailability.canMoveDown)
                            .accessibilityIdentifier("leafspan.mindmap.outline.moveDown")

                            Divider()

                            Button(action: onPromote) {
                                Label(String(localized: "Promote"), systemImage: "arrow.left")
                            }
                            .disabled(!selectedAvailability.canPromote)
                            .accessibilityIdentifier("leafspan.mindmap.outline.promote")

                            Button(action: onDemote) {
                                Label(String(localized: "Demote"), systemImage: "arrow.right")
                            }
                            .disabled(!selectedAvailability.canDemote)
                            .accessibilityIdentifier("leafspan.mindmap.outline.demote")

                            Divider()

                            Button(role: .destructive, action: onDeleteLeaf) {
                                Label(String(localized: "Delete Node"), systemImage: "trash")
                            }
                            .disabled(!selectedAvailability.canDeleteLeaf)
                            .accessibilityIdentifier("leafspan.mindmap.outline.deleteNode")

                            Button(role: .destructive, action: onRequestBranchDeletion) {
                                Label(String(localized: "Delete Branch"), systemImage: "trash.slash")
                            }
                            .disabled(!canDeleteSelectedBranch)
                            .accessibilityIdentifier("leafspan.mindmap.outline.deleteBranch")
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body)
                                .foregroundStyle(theme.accent)
                                .frame(
                                    width: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                                    height: IPadCompactMindMapHeaderPolicy.minimumControlTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(String(localized: "More Actions"))
                        .accessibilityIdentifier("leafspan.mindmap.outline.actions")
                    }
                }
                .padding(.leading, CGFloat(max(0, node.depth)) * 16)
                .listRowBackground(isSelected ? theme.accent.opacity(0.08) : Color.clear)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("leafspan.mindmap.compactOutline")
    }

    @ViewBuilder
    private func outlineLinkAccessory(for presentation: LeafspanMindMapNodePresentation, nodeID: Int) -> some View {
        let entries = presentation.links.compactMap { link -> (link: LeafspanMindMapNodeLink, url: URL)? in
            guard let url = link.url else { return nil }
            return (link, url)
        }
        if entries.count == 1, let entry = entries.first {
            Button {
                onOpenLink?(entry.url)
            } label: {
                Image(systemName: "link")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .frame(
                        width: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                        height: IPadCompactMindMapHeaderPolicy.minimumControlTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(String(localized: "Open Linked Source")) \(entry.link.label)")
            .accessibilityIdentifier("leafspan.mindmap.outline.link.\(nodeID)")
        } else if !entries.isEmpty {
            Menu {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    Button {
                        onOpenLink?(entry.url)
                    } label: {
                        Label(entry.link.label, systemImage: "link")
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "link")
                    Text("\(entries.count)")
                        .font(.caption2.monospacedDigit())
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.accent)
                .frame(
                    minWidth: IPadCompactMindMapHeaderPolicy.minimumControlTarget,
                    minHeight: IPadCompactMindMapHeaderPolicy.minimumControlTarget
                )
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(String(localized: "Open Linked Source")) \(entries.count)")
            .accessibilityIdentifier("leafspan.mindmap.outline.link.\(nodeID)")
        }
    }
}
