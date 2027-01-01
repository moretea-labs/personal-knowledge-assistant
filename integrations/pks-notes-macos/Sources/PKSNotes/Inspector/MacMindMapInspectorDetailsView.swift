import LeafspanShared
import SwiftUI

struct MacMindMapInspectorDetailsView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let draft: String
    let mindMapSelectionLine: Int?
    let isAnonymousDraft: Bool
    let theme: NotesTheme
    let onOpenKnowledgeLink: (String) -> Void
    var linkHealth: (String) -> MindMapLinkHealth = { _ in .valid }
    var onRepairKnowledgeLink: ((String) -> Void)? = nil
    let onBeginMindMapLink: (Int, Bool) -> Void
    let onRevealMarkdownLine: (Int) -> Void
    let onShowAnonymousDraftMessage: () -> Void

    var body: some View {
        let nodes = MindMapOutline.nodes(in: draft)
        let activeNode = mindMapSelectionLine.flatMap { id in nodes.first(where: { $0.id == id }) } ?? nodes.first
        if let node = activeNode {
            let presentation = MindMapOutline.presentation(for: node.title)
            let notes = presentation.body
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(MindMapTitleEmphasis.display(presentation.title))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                    Text("\(language.text("Level")) \(node.depth + 1)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 4)

                if !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(language.text("Notes").uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                        Text(notes)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 4)
                }

                if !presentation.links.isEmpty {
                    linkedSourcesSection(presentation.links)
                }

                if notes.isEmpty && presentation.links.isEmpty {
                    Text(language.text("No attached notes or links"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 4)
                }

                actionsSection(for: node.id)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .accessibilityIdentifier("pks-mind-map-inspector-details")
        } else {
            Text(language.text("Select a node to inspect its details."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func linkedSourcesSection(_ links: [MindMapLink]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(language.text("Linked Sources").uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
                .padding(.bottom, 2)
            ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                let isBroken = linkHealth(link.target) == .broken
                LeafspanHoverContainer { isHovered in
                    HStack(spacing: 6) {
                        Button {
                            if isBroken {
                                (onRepairKnowledgeLink ?? onOpenKnowledgeLink)(link.target)
                            } else {
                                onOpenKnowledgeLink(link.target)
                            }
                        } label: {
                            HStack(spacing: 7) {
                                LeafspanIcon(
                                    systemName: isBroken ? "exclamationmark.triangle.fill" : link.symbolName,
                                    size: 14
                                )
                                .foregroundStyle(
                                    isBroken ? Color.orange : (isHovered ? theme.brandAccent : .secondary)
                                )
                                .frame(width: 16, height: 16)
                                Text(link.label)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(
                                        isBroken ? Color.orange : (isHovered ? theme.brandAccent : .primary)
                                    )
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(link.target)

                        if isBroken {
                            Button(language.localized(en: "Repair", zh: "修复", ja: "修復")) {
                                (onRepairKnowledgeLink ?? onOpenKnowledgeLink)(link.target)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .tint(.orange)
                            .accessibilityIdentifier("pks-mind-map-inspector-repair-link")
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        isBroken
                            ? Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08)
                            : (isHovered
                                ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
                                : Color.clear),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
    }

    private func actionsSection(for nodeID: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            actionRow(title: language.text("Link Note"), symbol: "doc.text") {
                onBeginMindMapLink(nodeID, false)
            }
            actionRow(title: language.text("Link Section"), symbol: "list.bullet.indent") {
                onBeginMindMapLink(nodeID, true)
            }
            actionRow(title: language.text("Show in Markdown"), symbol: "square.and.pencil") {
                if isAnonymousDraft {
                    onShowAnonymousDraftMessage()
                } else {
                    onRevealMarkdownLine(nodeID)
                }
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private func actionRow(
        title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        LeafspanHoverContainer { isHovered in
            Button(action: action) {
                HStack(spacing: 8) {
                    LeafspanIcon(systemName: symbol, size: 15)
                        .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                        .frame(width: 16, height: 16)
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isHovered ? Color.primary : Color.primary.opacity(0.84))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    isHovered
                        ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
