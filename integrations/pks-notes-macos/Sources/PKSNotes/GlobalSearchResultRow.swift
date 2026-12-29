import AppKit
import SwiftUI

/// Renders a single row in the global search palette, including selection/hover
/// styling, VoiceOver accessibility actions, double-click open, and context menu.
struct GlobalSearchResultRow: View {
    let item: GlobalSearchItem
    let index: Int
    let trimmedQuery: String
    let language: AppLanguage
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
        .accessibilityValue(item.accessibilityDetails(language: language))
        .accessibilityHint(
            language.localized(
                en: "Selects this result; use the Open action or double-click to open",
                zh: "选择此结果；使用「打开」操作或双击打开",
                ja: "この結果を選択します。「開く」アクションまたはダブルクリックで開きます"
            )
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityAction(
            named: Text(language.localized(en: "Open", zh: "打开", ja: "開く")),
            onOpen
        )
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
                    Text(language.localized(en: "Content match", zh: "正文匹配", ja: "本文一致"))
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
            Button(
                language.localized(en: "Search in This Folder", zh: "在此文件夹中搜索", ja: "このフォルダ内を検索"),
                action: onSearchInFolder
            )
            .accessibilityIdentifier("leafspan-global-search-folder-scope")
        }
        if canLocateInLeafspan {
            Button(
                language.localized(en: "Reveal in Leafspan", zh: "在 Leafspan 文件树中定位", ja: "Leafspan のツリーで表示"),
                action: onLocateInLeafspan
            )
            .accessibilityIdentifier("leafspan-global-search-locate-in-tree")
        }
        Button(language.localized(en: "Open", zh: "打开", ja: "開く"), action: onOpen)
        if item.supportsQuickLook {
            Button(
                language.localized(en: "Quick Look", zh: "快速查看", ja: "クイックルック"),
                action: onPreview
            )
            .accessibilityIdentifier("leafspan-global-search-preview")
        }
        Button(language.localized(en: "Show in Finder", zh: "在 Finder 中显示", ja: "Finder で表示"), action: onReveal)
        Button(language.localized(en: "Copy Path", zh: "复制路径", ja: "パスをコピー"), action: onCopyPath)
        Button(language.localized(en: "Copy Name", zh: "复制名称", ja: "名前をコピー"), action: onCopyName)
    }
}
