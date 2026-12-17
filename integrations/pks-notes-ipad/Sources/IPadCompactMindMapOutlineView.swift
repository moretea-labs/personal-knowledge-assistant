import LeafspanShared
import SwiftUI

/// Compact iPhone outline-first Mind Map view (`IOS-PHONE-03`).
///
/// Renders the canonical `LeafspanMindMapNode` hierarchy with single-hand 44pt
/// targets, fold/unfold disclosure, and inline node actions so editing on a
/// 6.1"/6.7" screen never requires precision pan/zoom.
struct IPadCompactMindMapOutlineView: View {
    let nodes: [LeafspanMindMapNode]
    @Binding var selectedID: Int?
    @Binding var collapsed: Set<Int>
    let theme: IPadActiveTheme
    let onSelectNode: (Int) -> Void
    let onToggleCollapse: (Int) -> Void
    let onAddChild: () -> Void
    let onAddSibling: () -> Void
    let onBeginRename: () -> Void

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
                HStack(spacing: 8) {
                    if hasChildren {
                        Button {
                            onToggleCollapse(node.id)
                        } label: {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isCollapsed ? String(localized: "Expand") : String(localized: "Collapse"))
                        .accessibilityIdentifier("leafspan.mindmap.outline.toggle.\(node.id)")
                    } else {
                        Circle()
                            .fill(node.depth == 0 ? theme.accent : Color.secondary.opacity(0.45))
                            .frame(width: 6, height: 6)
                            .frame(width: 28, height: 28)
                    }

                    Button {
                        onSelectNode(node.id)
                    } label: {
                        Text(node.title)
                            .font(node.depth == 0 ? .headline : .body)
                            .foregroundStyle(isSelected ? theme.accent : theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isSelected {
                        Menu {
                            Button(action: onAddChild) {
                                Label(String(localized: "Add Child"), systemImage: "plus.square.on.square")
                            }
                            Button(action: onAddSibling) {
                                Label(String(localized: "Add Sibling"), systemImage: "plus")
                            }
                            Button(action: onBeginRename) {
                                Label(String(localized: "Rename"), systemImage: "pencil")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.body)
                                .foregroundStyle(theme.accent)
                                .frame(width: 36, height: 36)
                        }
                    }
                }
                .padding(.leading, CGFloat(max(0, node.depth)) * 16)
                .listRowBackground(isSelected ? theme.accent.opacity(0.08) : Color.clear)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("leafspan.mindmap.compactOutline")
    }
}
