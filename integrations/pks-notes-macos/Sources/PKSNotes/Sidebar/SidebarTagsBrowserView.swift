import LeafspanShared
import SwiftUI

/// Self-contained macOS sidebar browser for derived local `#tag`s and YAML frontmatter filtering.
/// Builds its index directly from workspace Markdown files on a background task — never persists a hidden database.
struct SidebarTagsBrowserView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let root: URL?
    let selectedURL: URL?
    var workspaceRevision: UInt64 = 0
    let theme: NotesTheme
    let onOpenFile: (URL) -> Void
    var currentWorkspaceRoot: (() -> URL?)? = nil
    let onPrefetchFile: (URL) -> Void

    @State private var index: LeafspanTagIndex = .empty
    @State private var isLoading = false
    @State private var selectedTag: String?
    @State private var filterText = ""
    @State private var reloadNonce = 0

    static func scanningLabel(for language: AppLanguage) -> String {
        language.localized(
            en: "Scanning local tags…",
            zh: "正在扫描本地标签…",
            ja: "ローカルタグをスキャン中…"
        )
    }

    static func filterPlaceholder(for language: AppLanguage) -> String {
        language.localized(
            en: "Filter #tag or status:active…",
            zh: "筛选 #标签 或 status:active…",
            ja: "#タグ または status:active で絞り込み…"
        )
    }

    static func matchCountLabel(_ count: Int, for language: AppLanguage) -> String {
        language.localized(
            en: "\(count)",
            zh: "\(count) 篇",
            ja: "\(count) 件"
        )
    }

    static func keysSummaryLabel(_ keys: [String], for language: AppLanguage) -> String {
        let joined = keys.prefix(3).joined(separator: ", ")
        return language.localized(
            en: "Keys: \(joined)",
            zh: "属性: \(joined)",
            ja: "キー: \(joined)"
        )
    }

    static func emptyStateTitle(for language: AppLanguage) -> String {
        language.localized(
            en: "No #tags in this workspace yet",
            zh: "当前工作区还没有 #标签",
            ja: "このワークスペースにはまだ #タグ がありません"
        )
    }

    static func emptyStateHint(for language: AppLanguage) -> String {
        language.localized(
            en: "Add #topic/subtopic inline or YAML frontmatter (tags: [study], status: active) at the top of any Markdown note to filter here.",
            zh: "在 Markdown 正文中使用 #项目/计划，或在文件顶部添加 YAML frontmatter（如 tags: [study]、status: active），即可按标签和属性筛选。",
            ja: "Markdown 本文に #テーマ/サブテーマ を書くか、ファイル先頭に YAML フロントマター（tags: [study], status: active など）を追加すると、ここで絞り込めます。"
        )
    }

    private var activeFrontmatterFilter: LeafspanFrontmatterFilter? {
        LeafspanFrontmatterFilter.parse(filterText)
    }

    private var trimmedFilter: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleTags: [LeafspanTagSummary] {
        guard !trimmedFilter.isEmpty, activeFrontmatterFilter == nil else {
            return index.tags
        }
        let needle = trimmedFilter.hasPrefix("#") ? String(trimmedFilter.dropFirst()) : trimmedFilter
        guard !needle.isEmpty else { return index.tags }
        return index.tags.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }

    private var hasActiveDocumentFilter: Bool {
        selectedTag != nil || activeFrontmatterFilter != nil
    }

    private var matchingNotes: [(url: URL, metadata: LeafspanDocumentMetadata)] {
        guard hasActiveDocumentFilter else { return [] }
        var matched: Set<String>?

        if let tag = selectedTag {
            matched = index.paths(matchingTag: tag, includeChildren: true)
        }
        if let fm = activeFrontmatterFilter {
            let fmPaths = index.paths(matchingFrontmatter: fm)
            if let existing = matched {
                matched = existing.intersection(fmPaths)
            } else {
                matched = fmPaths
            }
        }

        guard let paths = matched else { return [] }
        return paths.compactMap { path -> (url: URL, metadata: LeafspanDocumentMetadata)? in
            guard let meta = index.metadata(forPath: path) else { return nil }
            return (URL(fileURLWithPath: path), meta)
        }
        .sorted { lhs, rhs in
            lhs.url.deletingPathExtension().lastPathComponent
                .localizedStandardCompare(rhs.url.deletingPathExtension().lastPathComponent) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            filterBar

            if hasActiveDocumentFilter {
                activeFilterHeader
                matchedNotesSection
                Divider()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
            }

            if isLoading && index.tags.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(Self.scanningLabel(for: language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else if index.tags.isEmpty && !hasActiveDocumentFilter {
                emptyState
            } else {
                tagListSection
            }
        }
        .padding(.top, 2)
        .task(id: TaskKey(rootPath: root?.standardizedFileURL.path, workspaceRevision: workspaceRevision, nonce: reloadNonce)) {
            await rebuildIndex()
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanMacMarkdownDidSave)) { notification in
            guard MacPDFOverlaySyncPolicy.shouldRescan(
                savedURL: notification.object as? URL,
                workspaceRoot: root
            ) else { return }
            reloadNonce &+= 1
        }
    }

    private struct TaskKey: Equatable {
        let rootPath: String?
        let workspaceRevision: UInt64
        let nonce: Int
    }

    private func rebuildIndex() async {
        guard let root else {
            index = .empty
            selectedTag = nil
            isLoading = false
            return
        }
        isLoading = true
        let built = await Task.detached(priority: .userInitiated) {
            LeafspanTagIndex.build(root: root)
        }.value
        let liveRoot = currentWorkspaceRoot?() ?? root
        guard !Task.isCancelled,
              SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: root, currentRoot: liveRoot) else { return }
        index = built
        if let current = selectedTag,
           !built.tags.contains(where: { $0.id == current.lowercased() }) {
            selectedTag = nil
        }
        isLoading = false
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(
                    Self.filterPlaceholder(for: language),
                    text: $filterText
                )
                .font(.system(size: 11.5))
                .textFieldStyle(.plain)
                .accessibilityIdentifier("pks-tags-filter-input")

                if !filterText.isEmpty {
                    Button {
                        filterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.localized(en: "Clear filter", zh: "清除筛选", ja: "絞り込みをクリア"))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 27)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )

            Button {
                reloadNonce &+= 1
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(language.localized(
                en: "Rescan tags & frontmatter",
                zh: "重新扫描标签与 Frontmatter",
                ja: "タグとフロントマターを再スキャン"
            ))
            .accessibilityLabel(language.localized(
                en: "Rescan tags & frontmatter",
                zh: "重新扫描标签与 Frontmatter",
                ja: "タグとフロントマターを再スキャン"
            ))
            .accessibilityIdentifier("pks-tags-refresh")
        }
        .padding(.horizontal, 8)
    }

    private var activeFilterHeader: some View {
        HStack(spacing: 6) {
            if let tag = selectedTag {
                filterChip(text: "#\(tag)") {
                    selectedTag = nil
                }
            }
            if let fm = activeFrontmatterFilter {
                let label = fm.value.map { "\(fm.key):\($0)" } ?? "\(fm.key):*"
                filterChip(text: label) {
                    filterText = ""
                }
            }
            Spacer(minLength: 4)
            Text(Self.matchCountLabel(matchingNotes.count, for: language))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
    }

    private func filterChip(text: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help(language.text("Remove"))
            .accessibilityLabel(language.text("Remove"))
            .accessibilityIdentifier("leafspan.tags.filterChip.remove.\(text)")
        }
        .foregroundStyle(theme.brandAccent)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            theme.brandAccent.opacity(colorScheme == .dark ? 0.20 : 0.12),
            in: Capsule()
        )
    }

    @ViewBuilder
    private var matchedNotesSection: some View {
        if matchingNotes.isEmpty {
            Text(language.localized(
                en: "No notes match the active filter.",
                zh: "没有符合当前筛选条件的笔记。",
                ja: "現在の絞り込み条件に一致するノートはありません。"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(matchingNotes, id: \.url.path) { entry in
                    noteRow(entry.url, metadata: entry.metadata)
                }
            }
        }
    }

    private func noteRow(_ note: URL, metadata: LeafspanDocumentMetadata) -> some View {
        let isSelected = selectedURL?.standardizedFileURL == note.standardizedFileURL
        return LeafspanHoverContainer(onHoverChanged: { if $0 { onPrefetchFile(note) } }) { isHovered in
            Button {
                onOpenFile(note)
            } label: {
                HStack(spacing: 8) {
                    LeafspanIcon(systemName: "doc.text", size: 13.5)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(note.deletingPathExtension().lastPathComponent)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let status = metadata.frontmatter?.status, !status.isEmpty {
                                Text(status)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06),
                                        in: Capsule()
                                    )
                            }
                        }
                        Text(NoteTreePresentation.quickOpenFolder(for: note, in: root))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    isSelected
                        ? Color.primary.opacity(colorScheme == .dark ? 0.15 : 0.075)
                        : (isHovered
                           ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                           : .clear),
                    in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        }
        .pointingHandCursor()
        .accessibilityIdentifier("pks-tag-note-\(note.lastPathComponent)")
    }

    @ViewBuilder
    private var tagListSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !index.tags.isEmpty {
                HStack {
                    Text(language.localized(en: "All Tags", zh: "全部标签", ja: "すべてのタグ"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !index.frontmatterKeys.isEmpty {
                        Text(Self.keysSummaryLabel(index.frontmatterKeys, for: language))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 2)
            }

            if visibleTags.isEmpty {
                Text(language.localized(
                    en: "No matching tags.",
                    zh: "没有匹配的标签。",
                    ja: "一致するタグはありません。"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            } else {
                ForEach(visibleTags) { summary in
                    let active = selectedTag?.lowercased() == summary.id
                    LeafspanHoverContainer { isHovered in
                        Button {
                            selectedTag = active ? nil : summary.name
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "number")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(active ? theme.brandAccent : .secondary)
                                    .frame(width: 14)
                                Text(summary.name)
                                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? theme.brandAccent : .primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(summary.documentCount)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05),
                                        in: Capsule()
                                    )
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(
                                active
                                    ? theme.brandAccent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                    : (isHovered
                                       ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                       : .clear),
                                in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pks-sidebar-tag-\(summary.id)")
                    }
                    .pointingHandCursor()
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.emptyStateTitle(for: language))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Text(Self.emptyStateHint(for: language))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }
}
