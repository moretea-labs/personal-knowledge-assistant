import LeafspanShared
import SwiftUI

struct SidebarShortNotesRowView: View {
    let entry: LeafspanShortNoteStore.Entry
    let isSelected: Bool
    let isChecked: Bool
    let isSelectingForMerge: Bool
    let isItemBusy: Bool
    let canEnterMerge: Bool
    let theme: NotesTheme
    let language: AppLanguage
    let colorScheme: ColorScheme
    let relativeDateText: String
    let onTap: () -> Void
    let onPrefetch: () -> Void
    let onTogglePin: () -> Void
    let onPromoteToLongNote: () -> Void
    let onSelectForMerge: () -> Void
    let onDelete: () -> Void

    var body: some View {
        LeafspanHoverContainer { isHovered in
            VStack(alignment: .leading, spacing: 5) {
                Button(action: onTap) {
                    HStack(alignment: .top, spacing: 6) {
                        if isSelectingForMerge {
                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13))
                                .foregroundStyle(isChecked ? theme.brandAccent : .secondary)
                                .padding(.top, 1)
                        }
                        Text(entry.note.previewText.isEmpty ? entry.note.title : entry.note.previewText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected || isChecked ? .isSelected : [])
                .accessibilityRemoveTraits(isSelected || isChecked ? [] : .isSelected)

                footer(isHovered: isHovered)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected || isChecked
                    ? theme.brandAccent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                    : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04) : Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.02)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        entry.note.isPinned ? theme.brandAccent.opacity(0.32) : Color.primary.opacity(0.06),
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovering in
                if hovering { onPrefetch() }
            }
            .contextMenu {
                contextMenuContent
            }
        }
        .pointingHandCursor()
    }

    private func footer(isHovered: Bool) -> some View {
        HStack(spacing: 6) {
            if entry.note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.brandAccent)
            }
            if entry.note.source?.hasPrefix("voice") == true {
                Image(systemName: "waveform")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Text(relativeDateText)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 4)
            if isHovered && !isSelectingForMerge {
                HStack(spacing: 2) {
                    Button(action: onTogglePin) {
                        Image(systemName: entry.note.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(entry.note.isPinned ? theme.brandAccent : .secondary)
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .help(
                        entry.note.isPinned
                            ? language.localized(en: "Unpin", zh: "取消置顶", ja: "ピン留め解除")
                            : language.localized(en: "Pin", zh: "置顶", ja: "ピン留め")
                    )
                    .accessibilityLabel(
                        entry.note.isPinned
                            ? language.localized(en: "Unpin", zh: "取消置顶", ja: "ピン留め解除")
                            : language.localized(en: "Pin", zh: "置顶", ja: "ピン留め")
                    )

                    Button(action: onPromoteToLongNote) {
                        Image(systemName: "arrow.up.doc")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .help(language.localized(en: "Promote to Long Note", zh: "转为长笔记", ja: "長いノートに変換"))
                    .accessibilityLabel(language.localized(en: "Promote to Long Note", zh: "转为长笔记", ja: "長いノートに変換"))
                }
            } else {
                ForEach(entry.note.tags.prefix(2), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        Button(action: onTogglePin) {
            Label(
                entry.note.isPinned
                    ? language.localized(en: "Unpin", zh: "取消置顶", ja: "ピン留め解除")
                    : language.localized(en: "Pin", zh: "置顶", ja: "ピン留め"),
                systemImage: entry.note.isPinned ? "pin.slash" : "pin"
            )
        }
        .disabled(isItemBusy)

        Button(action: onPromoteToLongNote) {
            Label(language.localized(en: "Promote to Long Note", zh: "转为长笔记", ja: "長いノートに変換"), systemImage: "arrow.up.doc")
        }
        .disabled(isItemBusy)

        if canEnterMerge {
            Button(action: onSelectForMerge) {
                Label(language.localized(en: "Select for Merge", zh: "加入合并", ja: "統合対象に追加"), systemImage: "doc.on.doc")
            }
        }

        Divider()

        Button(role: .destructive, action: onDelete) {
            Label(language.localized(en: "Delete", zh: "删除", ja: "削除"), systemImage: "trash")
        }
        .disabled(isItemBusy)
    }
}
