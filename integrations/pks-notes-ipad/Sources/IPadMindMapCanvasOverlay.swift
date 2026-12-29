import LeafspanShared
import SwiftUI

/// Floating Mind Map canvas chrome (Undo/Redo, Expand All, Zoom/Fit, and
/// selected-node edit bar) extracted from `IPadMindMapPreview` (`ARCH-06`).
struct IPadMindMapCanvasOverlay: View {
    let isActive: Bool
    let theme: IPadActiveTheme
    let canUndo: Bool
    let canRedo: Bool
    let onUndo: () -> Void
    let onRedo: () -> Void
    let hasCollapsedNodes: Bool
    let hasSelection: Bool
    let showsSearchBar: Bool
    let showsMinimap: Bool
    var showsExportButton: Bool = false
    var isExporting: Bool = false
    let searchBar: AnyView?
    let minimap: AnyView?
    let selectedAvailability: LeafspanMindMapActionAvailability
    let canDeleteSelectedBranch: Bool
    let onToggleSearch: () -> Void
    let onToggleMinimap: () -> Void
    let onExpandAll: () -> Void
    let onZoomOut: () -> Void
    let onFit: () -> Void
    let onZoomIn: () -> Void
    var onExport: ((IPadMindMapExportFormat) -> Void)? = nil
    let onAddChild: () -> Void
    let onAddSibling: () -> Void
    let onBeginRename: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onPromote: () -> Void
    let onDemote: () -> Void
    let onDeleteLeaf: () -> Void
    let onRequestBranchDeletion: () -> Void
    let onClearSelection: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            topControlsBar
            if showsSearchBar, let searchBar {
                HStack {
                    Spacer()
                    searchBar
                }
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                Spacer()
                if hasSelection {
                    selectionActionBar
                }
                if hasSelection {
                    Spacer()
                }
                if showsMinimap, let minimap {
                    minimap
                }
            }
        }
        .padding(12)
    }

    private var topControlsBar: some View {
        HStack {
            if canUndo || canRedo || hasCollapsedNodes {
                HStack(spacing: 0) {
                    if canUndo || canRedo {
                        Button(action: onUndo) {
                            Image(systemName: "arrow.uturn.backward")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canUndo)
                        .foregroundStyle(canUndo ? theme.ink : theme.mutedInk)
                        .conditionalKeyboardShortcut(isActive, "z", modifiers: .command)
                        .accessibilityLabel(String(localized: "Undo"))
                        .accessibilityIdentifier("leafspan.mindmap.canvas.undo")

                        Button(action: onRedo) {
                            Image(systemName: "arrow.uturn.forward")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canRedo)
                        .foregroundStyle(canRedo ? theme.ink : theme.mutedInk)
                        .conditionalKeyboardShortcut(isActive, "z", modifiers: [.command, .shift])
                        .accessibilityLabel(String(localized: "Redo"))
                        .accessibilityIdentifier("leafspan.mindmap.canvas.redo")
                    }

                    if hasCollapsedNodes {
                        Button(action: onExpandAll) {
                            Image(systemName: "arrow.up.left.and.down.right.magnifyingglass")
                                .frame(
                                    width: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    height: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Expand All"))
                        .accessibilityIdentifier("leafspan.mindmap.canvas.expandAll")
                    }
                }
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(theme.hairline, lineWidth: 0.75)
                )
            }

            Spacer()

            HStack(spacing: 0) {
                Button(action: onToggleSearch) {
                    Image(systemName: "magnifyingglass")
                        .frame(
                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                }
                .buttonStyle(.plain)
                .foregroundStyle(showsSearchBar ? theme.accent : theme.ink)
                .conditionalKeyboardShortcut(isActive, "f", modifiers: .command)
                .accessibilityLabel(String(localized: "Search Nodes"))
                .accessibilityIdentifier("leafspan.mindmap.canvas.search")

                Button(action: onToggleMinimap) {
                    Image(systemName: "map")
                        .frame(
                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                }
                .buttonStyle(.plain)
                .foregroundStyle(showsMinimap ? theme.accent : theme.ink)
                .accessibilityLabel(String(localized: "Toggle Minimap"))
                .accessibilityIdentifier("leafspan.mindmap.canvas.minimapToggle")

                Button(action: onZoomOut) {
                    Image(systemName: "minus.magnifyingglass")
                        .frame(
                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Zoom Out"))
                .accessibilityIdentifier("leafspan.mindmap.canvas.zoomOut")

                Button(action: onFit) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .frame(
                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Fit Mind Map"))
                .accessibilityIdentifier("leafspan.mindmap.canvas.fit")

                Button(action: onZoomIn) {
                    Image(systemName: "plus.magnifyingglass")
                        .frame(
                            width: LeafspanDesignMetrics.minimumInteractiveTarget,
                            height: LeafspanDesignMetrics.minimumInteractiveTarget
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Zoom In"))
                .accessibilityIdentifier("leafspan.mindmap.canvas.zoomIn")

                if showsExportButton, let onExport {
                    IPadMindMapExportMenuButton(
                        isExporting: isExporting,
                        isDisabled: false,
                        accessibilityID: "leafspan.mindmap.canvas.export",
                        minimumTargetSize: LeafspanDesignMetrics.minimumInteractiveTarget,
                        onExport: onExport
                    )
                }
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.hairline, lineWidth: 0.75)
            )
        }
    }

    private var selectionActionBar: some View {
        HStack(spacing: 0) {
            Button(action: onAddChild) {
                Image(systemName: "arrow.turn.down.right")
                    .frame(
                        width: LeafspanDesignMetrics.minimumInteractiveTarget,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Child"))
            .accessibilityIdentifier("leafspan.mindmap.canvas.addChild")

            Button(action: onAddSibling) {
                Image(systemName: "plus")
                    .frame(
                        width: LeafspanDesignMetrics.minimumInteractiveTarget,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Sibling"))
            .accessibilityIdentifier("leafspan.mindmap.canvas.addSibling")

            Button(action: onBeginRename) {
                Image(systemName: "pencil")
                    .frame(
                        width: LeafspanDesignMetrics.minimumInteractiveTarget,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Rename"))
            .accessibilityIdentifier("leafspan.mindmap.canvas.rename")

            Menu {
                Button(action: onMoveUp) {
                    Label(String(localized: "Move Up"), systemImage: "arrow.up")
                }
                .disabled(!selectedAvailability.canMoveUp)
                .accessibilityIdentifier("leafspan.mindmap.canvas.moveUp")

                Button(action: onMoveDown) {
                    Label(String(localized: "Move Down"), systemImage: "arrow.down")
                }
                .disabled(!selectedAvailability.canMoveDown)
                .accessibilityIdentifier("leafspan.mindmap.canvas.moveDown")

                Divider()

                Button(action: onPromote) {
                    Label(String(localized: "Promote"), systemImage: "arrow.left")
                }
                .disabled(!selectedAvailability.canPromote)
                .accessibilityIdentifier("leafspan.mindmap.canvas.promote")

                Button(action: onDemote) {
                    Label(String(localized: "Demote"), systemImage: "arrow.right")
                }
                .disabled(!selectedAvailability.canDemote)
                .accessibilityIdentifier("leafspan.mindmap.canvas.demote")

                Divider()

                Button(role: .destructive, action: onDeleteLeaf) {
                    Label(String(localized: "Delete Node"), systemImage: "trash")
                }
                .disabled(!selectedAvailability.canDeleteLeaf)
                .accessibilityIdentifier("leafspan.mindmap.canvas.deleteNode")

                Button(role: .destructive, action: onRequestBranchDeletion) {
                    Label(String(localized: "Delete Branch"), systemImage: "trash.slash")
                }
                .disabled(!canDeleteSelectedBranch)
                .accessibilityIdentifier("leafspan.mindmap.canvas.deleteBranch")
            } label: {
                Image(systemName: "ellipsis")
                    .frame(
                        width: LeafspanDesignMetrics.minimumInteractiveTarget,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "More Actions"))
            .accessibilityIdentifier("leafspan.mindmap.canvas.moreMenu")

            Rectangle()
                .fill(theme.hairline)
                .frame(width: 1, height: 18)

            Button(action: onClearSelection) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.mutedInk)
                    .frame(
                        width: LeafspanDesignMetrics.minimumInteractiveTarget,
                        height: LeafspanDesignMetrics.minimumInteractiveTarget
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Clear Selection"))
            .accessibilityIdentifier("leafspan.mindmap.canvas.clearSelection")
        }
        .font(.subheadline)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: 0.75)
        )
    }
}
