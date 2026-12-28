import AppKit
import SwiftUI

/// Renders a single row in the global search palette, including selection/hover
/// styling, VoiceOver accessibility actions, double-click open, and context menu.
struct GlobalSearchResultRow: View {
    let item: GlobalSearchItem
    let index: Int
    let trimmedQuery: String
    let chinese: Bool
    let selected: Bool
    let isHovered: Bool
    let badge: String?
    let canSearchInFolder: Bool
    let canLocateInLeafspan: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onSearchInFolder: () -> Void
    let onLocateInLeafspan: () -> Void
    let onPreview: () -> Void
    let onReveal: () -> Void
    let onCopyPath: () -> Void
    let onCopyName: () -> Void

    var body: some View {
        Button(action: onSelect) {
            rowContent
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.accessibilityDetails(chinese: chinese))
        .accessibilityHint(
            chinese
                ? "选择此结果；使用「打开」操作或双击打开"
                : "Selects this result; use the Open action or double-click to open"
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityAction(named: Text(chinese ? "打开" : "Open"), onOpen)
        .simultaneousGesture(TapGesture(count: 2).onEnded(onOpen))
        .onHover(perform: onHoverChanged)
        .contextMenu { contextMenuItems }
        .accessibilityIdentifier("leafspan-global-result-\(index)")
    }

    private var rowContent: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: GlobalSearchIconCache.icon(for: item))
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 22, height: 22)
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(GlobalSearchHighlight.attributed(
                        item.title,
                        query: trimmedQuery,
                        baseFont: .system(size: 13, weight: .medium)
                    ))
                    .lineLimit(1)

                    Spacer(minLength: 4)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                    }
                }

                Text(item.subtitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)

                if let snippet = item.snippet,
                   !snippet.isEmpty,
                   snippet != item.subtitle {
                    Text(GlobalSearchHighlight.attributed(
                        snippet,
                        query: trimmedQuery,
                        baseFont: .system(size: 11)
                    ))
                    .lineLimit(2)
                    .foregroundStyle(.secondary.opacity(0.85))
                } else if item.spotlightContentMatch {
                    Text(chinese ? "正文匹配" : "Content match")
                        .lineLimit(1)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            selected
                ? Color.accentColor.opacity(0.16)
                : (isHovered ? Color.primary.opacity(0.04) : .clear),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if case .folder = item.kind, canSearchInFolder {
            Button(chinese ? "在此文件夹中搜索" : "Search in This Folder", action: onSearchInFolder)
                .accessibilityIdentifier("leafspan-global-search-folder-scope")
        }
        if canLocateInLeafspan {
            Button(chinese ? "在 Leafspan 文件树中定位" : "Reveal in Leafspan", action: onLocateInLeafspan)
                .accessibilityIdentifier("leafspan-global-search-locate-in-tree")
        }
        Button(chinese ? "打开" : "Open", action: onOpen)
        if item.supportsQuickLook {
            Button(chinese ? "快速查看" : "Quick Look", action: onPreview)
                .accessibilityIdentifier("leafspan-global-search-preview")
        }
        Button(chinese ? "在 Finder 中显示" : "Show in Finder", action: onReveal)
        Button(chinese ? "复制路径" : "Copy Path", action: onCopyPath)
        Button(chinese ? "复制名称" : "Copy Name", action: onCopyName)
    }
}
