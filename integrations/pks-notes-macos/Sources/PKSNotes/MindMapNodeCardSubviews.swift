import AppKit
import LeafspanShared
import SwiftUI

struct MindMapNodeContextMenuState {
    let node: MindMapNode
    let hasChildren: Bool
    let isCollapsed: Bool
    let isEditingThisNode: Bool
    let isEditingAnyNode: Bool
    let canAddNodeFromMenu: Bool
    let availability: MindMapActionAvailability
    let canDeleteBranch: Bool
    let language: AppLanguage
}

struct MindMapNodeContextMenuHandlers {
    let onAddChild: () -> Void
    let onAddSibling: () -> Void
    let onBeginRename: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onPromote: () -> Void
    let onDemote: () -> Void
    let onToggleBranch: () -> Void
    let onToggleTask: () -> Void
    let onBoldTitle: () -> Void
    let onItalicTitle: () -> Void
    let onLinkNote: () -> Void
    let onLinkSection: () -> Void
    let onCreateLinkedNote: () -> Void
    let onShowInMarkdown: () -> Void
    let onDeleteLeaf: () -> Void
    let onDeleteBranch: () -> Void
}

struct MindMapNodeContextMenuContent: View {
    let state: MindMapNodeContextMenuState
    let handlers: MindMapNodeContextMenuHandlers

    var body: some View {
        let language = state.language
        let availability = state.availability
        let isEditingAny = state.isEditingAnyNode

        Group {
            Button(language.text("Add Child"), systemImage: "plus", action: handlers.onAddChild)
                .disabled(!state.canAddNodeFromMenu)
                .accessibilityIdentifier("pks-mind-map-context-add-child")
            Button(language.text("Add Sibling"), systemImage: "plus.square.on.square", action: handlers.onAddSibling)
                .disabled(!state.canAddNodeFromMenu)
                .accessibilityIdentifier("pks-mind-map-context-add-sibling")
            Divider()
            Button(language.text("Rename node"), systemImage: "pencil") {
                guard !state.isEditingThisNode else { return }
                handlers.onBeginRename()
            }
            Button(language.text("Move Up"), systemImage: "arrow.up", action: handlers.onMoveUp)
                .disabled(isEditingAny || !availability.canMoveUp)
                .accessibilityIdentifier("pks-mind-map-context-move-up")
            Button(language.text("Move Down"), systemImage: "arrow.down", action: handlers.onMoveDown)
                .disabled(isEditingAny || !availability.canMoveDown)
                .accessibilityIdentifier("pks-mind-map-context-move-down")
            Divider()
            Button(language.text("Promote node"), systemImage: "arrow.left", action: handlers.onPromote)
                .disabled(isEditingAny || !availability.canPromote)
                .accessibilityIdentifier("pks-mind-map-context-promote")
            Button(language.text("Make child of previous sibling"), systemImage: "arrow.right", action: handlers.onDemote)
                .disabled(isEditingAny || !availability.canDemote)
                .accessibilityIdentifier("pks-mind-map-context-demote")
            Button(
                language.text("Toggle branch"),
                systemImage: state.isCollapsed ? "chevron.right" : "chevron.down",
                action: handlers.onToggleBranch
            )
            .disabled(isEditingAny || !state.hasChildren)
            .accessibilityIdentifier("pks-mind-map-context-toggle-branch")
        }

        Group {
            Divider()
            if let task = MindMapTaskNode.parse(state.node.title) {
                Button(
                    language.text("Toggle task completion"),
                    systemImage: task.checked ? "checkmark.circle.fill" : "circle",
                    action: handlers.onToggleTask
                )
                .disabled(isEditingAny)
                .accessibilityIdentifier("pks-mind-map-context-toggle-task")
            }
            Divider()
            Button(language.text("Bold node title"), systemImage: "bold", action: handlers.onBoldTitle)
            Button(language.text("Italic node title"), systemImage: "italic", action: handlers.onItalicTitle)
            Divider()
            Button(language.text("Link Note"), systemImage: "doc.text", action: handlers.onLinkNote)
                .accessibilityIdentifier("pks-mind-map-context-link-note")
            Button(language.text("Link Section"), systemImage: "text.badge.plus", action: handlers.onLinkSection)
                .accessibilityIdentifier("pks-mind-map-context-link-section")
            Button(language.text("Create Linked Note"), systemImage: "doc.badge.plus", action: handlers.onCreateLinkedNote)
                .accessibilityIdentifier("pks-mind-map-context-create-linked-note")
            Button(language.text("Show in Markdown"), systemImage: "text.cursor", action: handlers.onShowInMarkdown)
                .disabled(isEditingAny)
            Divider()
            Button(language.text("Delete Leaf"), systemImage: "trash", action: handlers.onDeleteLeaf)
                .disabled(isEditingAny || !availability.canDeleteLeaf)
                .accessibilityIdentifier("pks-mind-map-context-delete-leaf")
            Button(language.text("Delete Branch"), systemImage: "trash.slash", role: .destructive, action: handlers.onDeleteBranch)
                .disabled(isEditingAny || !state.canDeleteBranch)
                .accessibilityIdentifier("pks-mind-map-context-delete-branch")
        }
    }
}

struct MindMapNodeCardView: View {
    let node: MindMapNode
    let presentation: MindMapNodePresentation
    let hasChildren: Bool
    let branch: Int
    let exporting: Bool
    let mapStyle: MindMapVisualStyle
    let colorScheme: ColorScheme
    let language: AppLanguage
    let isSelected: Bool
    let isCollapsed: Bool
    let isEditingThisNode: Bool
    let dropTargetDisabled: Bool
    let dragPayload: MindMapNodeDragPayload

    @Binding var renameTitle: String
    @FocusState.Binding var titleEditorFocused: Bool

    let onToggleTask: () -> Void
    let onToggleCollapse: () -> Void
    let onAddChildFromEditor: () -> Void
    let onAddSiblingFromEditor: () -> Void
    let onFinishRename: (Bool) -> Void
    let onSelectNode: () -> Void
    let onDoubleTapRename: () -> Void
    let onOpenLink: (String) -> Void
    var linkHealth: (String) -> MindMapLinkHealth = { _ in .valid }
    var onRepairLink: ((String) -> Void)? = nil
    let onNodeDrop: ([MindMapNodeDragPayload], CGPoint) -> Bool
    let onExternalDrop: ([NSItemProvider]) -> Bool
    let makeContextMenuState: () -> MindMapNodeContextMenuState
    let contextMenuHandlers: MindMapNodeContextMenuHandlers

    var body: some View {
        let task = MindMapTaskNode.parse(presentation.title)
        let visibleTitle = task?.title ?? presentation.title
        let accent = mapStyle.branchColor(branch)
        let highlighted = !exporting && isSelected
        let cardRadius = mapStyle.cardRadius

        HStack(spacing: MindMapNodeCardMetrics.horizontalSpacing) {
            if mapStyle.usesBranchColors && node.depth > 0 {
                Capsule()
                    .fill(accent)
                    .frame(width: MindMapNodeCardMetrics.branchAccentWidth, height: 24)
                    .accessibilityHidden(true)
            }
            if let task {
                taskAccessory(task: task, accent: accent)
            }
            disclosureAccessory
            titleOrInlineEditor(visibleTitle: visibleTitle, highlighted: highlighted)
            Spacer(minLength: 0)
            linkAccessory
        }
        .padding(.horizontal, MindMapNodeCardMetrics.horizontalPadding)
        .padding(.vertical, MindMapNodeCardMetrics.verticalPadding)
        .background(cardBackground(accent: accent, highlighted: highlighted, cardRadius: cardRadius))
        .overlay { cardOutline(accent: accent, highlighted: highlighted, cardRadius: cardRadius) }
        .contentShape(RoundedRectangle(cornerRadius: cardRadius))
        .modifier(
            MindMapNodeDropTargetModifier(
                exporting: dropTargetDisabled,
                dragPayload: dragPayload,
                accent: accent,
                cornerRadius: cardRadius,
                onNodeDrop: onNodeDrop,
                onExternalDrop: onExternalDrop
            )
        )
        .contextMenu {
            MindMapNodeContextMenuContent(
                state: makeContextMenuState(),
                handlers: contextMenuHandlers
            )
        }
        // The double-tap must be declared first; otherwise the single tap
        // recognizes the first click and the rename gesture never fires.
        .onTapGesture(count: 2, perform: onDoubleTapRename)
        .onTapGesture(perform: onSelectNode)
    }

    @ViewBuilder
    private func taskAccessory(task: MindMapTaskNode.Display, accent: Color) -> some View {
        let icon = Image(systemName: task.checked ? "checkmark.square.fill" : "square")
            .foregroundStyle(task.checked ? accent : Color.secondary)
            .font(.system(size: 14))
        if exporting {
            icon
                .frame(width: MindMapNodeCardMetrics.taskAccessoryWidth, height: 24)
                .accessibilityHidden(true)
        } else {
            let label = language.text(task.checked ? "Mark task incomplete" : "Mark task complete")
            Button(action: onToggleTask) {
                icon.frame(minWidth: MindMapNodeCardMetrics.taskAccessoryWidth, minHeight: 24)
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityValue(MindMapTaskAccessibility.accessibilityValue(isCompleted: task.checked, language: language))
            .accessibilityIdentifier("pks-mind-map-task-\(node.id)")
        }
    }

    @ViewBuilder
    private var disclosureAccessory: some View {
        if hasChildren {
            let symbol = Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 11, weight: .semibold))
            if exporting {
                symbol
                    .frame(width: MindMapNodeCardMetrics.disclosureAccessoryWidth, height: 24)
                    .accessibilityHidden(true)
            } else {
                let disclosureTitle = language.text(isCollapsed ? "Expand Branch" : "Collapse Branch")
                Button(action: onToggleCollapse) {
                    symbol
                        .frame(width: MindMapNodeCardMetrics.disclosureAccessoryWidth, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(disclosureTitle)
                .accessibilityIdentifier("pks-mind-map-disclosure-\(node.id)")
                .accessibilityLabel(disclosureTitle)
                .accessibilityValue(
                    MindMapDisclosureAccessibility.accessibilityValue(
                        isExpanded: !isCollapsed, language: language
                    )
                )
            }
        } else {
            Color.clear.frame(width: MindMapNodeCardMetrics.disclosureAccessoryWidth, height: 24)
        }
    }

    @ViewBuilder
    private func titleOrInlineEditor(visibleTitle: String, highlighted: Bool) -> some View {
        if !exporting && isEditingThisNode {
            TextField(language.text("Node title"), text: $renameTitle)
                .textFieldStyle(.plain)
                .font(.system(size: node.depth == 0 ? 16 : 14,
                              weight: .medium, design: mapStyle.fontDesign))
                .focused($titleEditorFocused)
                .onKeyPress(.tab, phases: .down) { _ in
                    onAddChildFromEditor()
                    return .handled
                }
                .onSubmit(onAddSiblingFromEditor)
                .onExitCommand { onFinishRename(false) }
                .onKeyPress(.escape) {
                    onFinishRename(false)
                    return .handled
                }
                .accessibilityIdentifier("pks-mind-map-inline-title")
                .onAppear {
                    Task { @MainActor in
                        await Task.yield()
                        titleEditorFocused = true
                    }
                }
            Button { onFinishRename(true) } label: {
                Image(systemName: "checkmark").font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .help(language.text("Save"))
            .accessibilityLabel(language.text("Save"))
            .accessibilityIdentifier("pks-mind-map-inline-save")
            Button { onFinishRename(false) } label: {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(language.text("Cancel"))
            .accessibilityLabel(language.text("Cancel"))
            .accessibilityIdentifier("pks-mind-map-inline-cancel")
        } else {
            Text(MindMapTitleEmphasis.display(visibleTitle))
                .font(.system(size: node.depth == 0 ? 16 : 14,
                              weight: node.depth == 0 ? .semibold : .medium,
                              design: mapStyle.fontDesign))
                .fixedSize(horizontal: false, vertical: true)
                .help(visibleTitle)
                .accessibilityIdentifier("pks-mind-map-node-\(node.id)")
                .accessibilityValue(
                    MindMapNodeAccessibility.accessibilityValue(
                        level: node.depth + 1,
                        isSelected: highlighted,
                        language: language
                    )
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityAddTraits(MindMapSelectionAccessibility.selectionTraits(isSelected: highlighted))
                .accessibilityRemoveTraits(MindMapSelectionAccessibility.removedSelectionTraits(isSelected: highlighted))
                .accessibilityAction { onSelectNode() }
        }
    }

    @ViewBuilder
    private var linkAccessory: some View {
        if presentation.links.count == 1, let link = presentation.links.first {
            let health = exporting ? .valid : linkHealth(link.target)
            let isBroken = health == .broken
            if exporting {
                Image(systemName: link.symbolName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } else if isBroken {
                Button {
                    (onRepairLink ?? onOpenLink)(link.target)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(language.localized(en: "Repair", zh: "修复", ja: "修復"))
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help(
                    language.localized(
                        en: "Broken link — click to repair · \(link.label)",
                        zh: "断链 — 点击修复 · \(link.label)",
                        ja: "リンク切れ — クリックして修復 · \(link.label)"
                    )
                )
                .accessibilityLabel(
                    language.localized(
                        en: "Repair broken link \(link.label)",
                        zh: "修复断链 \(link.label)",
                        ja: "リンク切れを修復 \(link.label)"
                    )
                )
                .accessibilityIdentifier("pks-mind-map-node-broken-link-\(node.id)")
            } else {
                Button { onOpenLink(link.target) } label: {
                    Image(systemName: link.symbolName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("\(language.text("Open linked source")) · \(link.label)")
                .accessibilityLabel("\(language.text("Open linked source")) \(link.label)")
                .accessibilityIdentifier("pks-mind-map-node-link-\(node.id)")
            }
        } else if presentation.links.count > 1 {
            let brokenCount = exporting ? 0 : presentation.links.filter { linkHealth($0.target) == .broken }.count
            let hasBroken = brokenCount > 0
            let badgeSymbol = hasBroken
                ? "exclamationmark.triangle.fill"
                : (presentation.links.allSatisfy(\.isHandwrittenNotebook) ? "pencil.and.outline" : "link")
            let badge = HStack(spacing: 3) {
                Image(systemName: badgeSymbol)
                Text("\(presentation.links.count)")
                    .font(.caption2.monospacedDigit())
            }
            .font(.caption)
            .foregroundStyle(hasBroken ? Color.orange : .secondary)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(
                hasBroken
                    ? Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.12)
                    : Color.primary.opacity(0.055),
                in: Capsule()
            )

            if exporting {
                badge.accessibilityHidden(true)
            } else {
                Menu {
                    ForEach(Array(presentation.links.enumerated()), id: \.offset) { _, link in
                        if linkHealth(link.target) == .broken {
                            Button { (onRepairLink ?? onOpenLink)(link.target) } label: {
                                Label(
                                    language.localized(
                                        en: "Repair: \(link.label)",
                                        zh: "修复：\(link.label)",
                                        ja: "修復: \(link.label)"
                                    ),
                                    systemImage: "exclamationmark.triangle.fill"
                                )
                            }
                            .help(link.target)
                        } else {
                            Button { onOpenLink(link.target) } label: {
                                Label(link.label, systemImage: link.symbolName)
                            }
                            .help(link.target)
                        }
                    }
                } label: {
                    badge
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help(
                    hasBroken
                        ? language.localized(
                            en: "\(brokenCount) broken link(s) — click to inspect or repair",
                            zh: "\(brokenCount) 条断链 — 点击查看或修复",
                            ja: "\(brokenCount) 件のリンク切れ — クリックして確認または修復"
                        )
                        : language.text("Open linked source")
                )
                .accessibilityLabel("\(language.text("Open linked source")) \(presentation.links.count)")
                .accessibilityIdentifier(
                    hasBroken
                        ? "pks-mind-map-node-broken-link-\(node.id)"
                        : "pks-mind-map-node-link-\(node.id)"
                )
            }
        }
    }

    private func cardBackground(accent: Color, highlighted: Bool, cardRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cardRadius)
            .fill(
                highlighted ? accent.opacity(colorScheme == .dark ? 0.32 : 0.22)
                            : mapStyle.fill(depth: node.depth, branch: branch, scheme: colorScheme)
            )
            .shadow(
                color: .black.opacity(mapStyle.nodeShadowOpacity(depth: node.depth)),
                radius: mapStyle.nodeShadowRadius,
                y: mapStyle.nodeShadowYOffset
            )
    }

    private func cardOutline(accent: Color, highlighted: Bool, cardRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cardRadius)
            .strokeBorder(
                highlighted
                    ? accent.opacity(0.85)
                    : mapStyle.outline(depth: node.depth, branch: branch),
                style: StrokeStyle(
                    lineWidth: highlighted ? 1.8 : mapStyle.unselectedOutlineWidth
                )
            )
            .allowsHitTesting(false)
    }
}

struct MindMapShortcutHelpPopover: View {
    let language: AppLanguage

    private static let rows: [(String, String)] = [
        ("↑ / ↓", "Select previous / next node"),
        ("← / →", "Parent / child; collapse / expand"),
        ("⌥ ↑ / ⌥ ↓", "Move node up / down"),
        ("⌥ ←", "Promote node"),
        ("⌥ →", "Make child of previous sibling"),
        ("Tab", "Add Child"),
        ("Return", "Add Sibling"),
        ("E", "Rename node"),
        ("⌘ B / ⌘ I", "Bold / Italic node title"),
        ("⌘ Return", "Toggle task completion"),
        ("Space", "Collapse / expand branch"),
        ("Delete", "Delete Leaf"),
        ("⌘ Delete", "Delete Branch"),
        ("⌘ + / ⌘ −", "Zoom in / out"),
        ("⌘ 0 / ⇧ 1", "Fit map to window"),
        ("⇧ 0", "Center Root Node"),
        ("Esc", "Clear selection")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(language.text("Mind Map Shortcuts"))
                .font(.headline)
            ForEach(Self.rows, id: \.0) { shortcut, description in
                HStack(spacing: 14) {
                    Text(shortcut)
                        .font(.system(.caption, design: .monospaced, weight: .medium))
                        .frame(width: 112, alignment: .leading)
                    Text(language.text(description))
                        .font(.subheadline)
                    Spacer(minLength: 0)
                }
            }
            Text(language.text("Shortcuts work when the map is focused, not while editing a node title."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 410, alignment: .leading)
    }
}

struct MindMapDetailsLinkedSourcesSection: View {
    let links: [MindMapLink]
    let language: AppLanguage
    let linkHealth: (String) -> MindMapLinkHealth
    let openLink: (String) -> Void
    let repairLink: ((String) -> Void)?

    var body: some View {
        Text(language.text("Linked Sources"))
            .font(.subheadline.weight(.semibold))
        ForEach(Array(links.enumerated()), id: \.offset) { _, link in
            let isBroken = linkHealth(link.target) == .broken
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button {
                    if isBroken {
                        (repairLink ?? openLink)(link.target)
                    } else {
                        openLink(link.target)
                    }
                } label: {
                    Label(
                        link.label,
                        systemImage: isBroken ? "exclamationmark.triangle.fill" : link.symbolName
                    )
                    .foregroundStyle(isBroken ? Color.orange : Color.accentColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
                }
                .buttonStyle(.link)
                .help(link.target)

                if isBroken {
                    Button(language.localized(en: "Repair", zh: "修复", ja: "修復")) {
                        (repairLink ?? openLink)(link.target)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.orange)
                }
            }
        }
    }
}
