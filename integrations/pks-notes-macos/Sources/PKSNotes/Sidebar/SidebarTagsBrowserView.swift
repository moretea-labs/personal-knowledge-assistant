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
    var protectedFilePaths: Set<String> = []
    let theme: NotesTheme
    let onOpenFile: (URL) -> Void
    var currentWorkspaceRoot: (() -> URL?)? = nil
    let onPrefetchFile: (URL) -> Void
    var onPrepareVaultTagMutation: (@MainActor ([URL]) async -> String?)? = nil
    var onVaultTagMutated: (@MainActor (LeafspanVaultTagMutationReport) async -> Void)? = nil

    @State private var index: LeafspanTagIndex = .empty
    @State private var isLoading = false
    @State private var selectedTag: String?
    @State private var filterText = ""
    @State private var reloadNonce = 0
    @State private var collapsedTagIDs: Set<String> = []
    @State private var isMutatingTag = false
    @State private var mutationFeedback: String?
    @State private var mutationFeedbackIsError = false

    @State private var pendingRenameNode: LeafspanTagTreeNode?
    @State private var renameTargetText = ""
    @State private var pendingMergeNode: LeafspanTagTreeNode?
    @State private var mergeTargetText = ""
    @State private var pendingDeleteNode: LeafspanTagTreeNode?

    nonisolated static func shouldIncludeFile(_ url: URL, protectedFilePaths: Set<String>) -> Bool {
        guard !protectedFilePaths.isEmpty else { return true }
        let normalizedProtected = Set(protectedFilePaths.flatMap { path -> [String] in
            let std = URL(fileURLWithPath: path).standardizedFileURL
            return [std.path, std.resolvingSymlinksInPath().standardizedFileURL.path]
        })
        let std = url.standardizedFileURL
        if normalizedProtected.contains(std.path) { return false }
        return !normalizedProtected.contains(std.resolvingSymlinksInPath().standardizedFileURL.path)
    }

    private var protectedSignature: String {
        protectedFilePaths.sorted().joined(separator: "\n")
    }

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

    private var visibleTagTree: [LeafspanTagTreeNode] {
        if activeFrontmatterFilter != nil {
            return index.tagTree(matching: nil)
        }
        return index.tagTree(matching: trimmedFilter.isEmpty ? nil : trimmedFilter)
    }

    private var flattenedVisibleNodes: [LeafspanTagTreeNode] {
        let forceExpand = !trimmedFilter.isEmpty && activeFrontmatterFilter == nil
        var result: [LeafspanTagTreeNode] = []
        func visit(_ nodes: [LeafspanTagTreeNode]) {
            for node in nodes {
                result.append(node)
                if !node.children.isEmpty && (forceExpand || !collapsedTagIDs.contains(node.id)) {
                    visit(node.children)
                }
            }
        }
        visit(visibleTagTree)
        return result
    }

    private var frontmatterKeySummaries: [LeafspanFrontmatterKeySummary] {
        index.frontmatterKeySummaries()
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

            if let feedback = mutationFeedback {
                HStack(spacing: 6) {
                    Image(systemName: mutationFeedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(mutationFeedbackIsError ? Color.orange : theme.brandAccent)
                    Text(feedback)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        mutationFeedback = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .padding(.horizontal, 8)
            }

            if !frontmatterKeySummaries.isEmpty {
                frontmatterKeyChipsStrip
            }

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
        .task(id: TaskKey(rootPath: root?.standardizedFileURL.path, workspaceRevision: workspaceRevision, nonce: reloadNonce, protectedSignature: protectedSignature)) {
            await rebuildIndex()
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanMacMarkdownDidSave)) { notification in
            guard MacPDFOverlaySyncPolicy.shouldRescan(
                savedURL: notification.object as? URL,
                workspaceRoot: root
            ) else { return }
            reloadNonce &+= 1
        }
        .alert(
            language.localized(en: "Rename Tag", zh: "重命名标签", ja: "タグ名を変更"),
            isPresented: Binding(
                get: { pendingRenameNode != nil },
                set: { if !$0 { pendingRenameNode = nil } }
            )
        ) {
            TextField(
                language.localized(en: "New tag name", zh: "新标签名", ja: "新しいタグ名"),
                text: $renameTargetText
            )
            Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル"), role: .cancel) {
                pendingRenameNode = nil
            }
            Button(language.localized(en: "Rename", zh: "重命名", ja: "変更")) {
                if let node = pendingRenameNode {
                    let target = renameTargetText
                    pendingRenameNode = nil
                    runVaultTagMutation(
                        .rename(from: node.fullPath, to: target, includeChildren: !node.children.isEmpty),
                        sourceTag: node.fullPath,
                        replacementTag: target
                    )
                }
            }
            .disabled(renameTargetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            if let node = pendingRenameNode {
                Text(language.localized(
                    en: "Rename #\(node.fullPath) across \(node.documentCount) note(s) in this workspace.",
                    zh: "将在当前工作区的 \(node.documentCount) 篇笔记中重命名 #\(node.fullPath)。",
                    ja: "このワークスペース内の \(node.documentCount) 件のノートで #\(node.fullPath) の名前を変更します。"
                ))
            }
        }
        .alert(
            language.localized(en: "Merge Tag", zh: "合并标签", ja: "タグを統合"),
            isPresented: Binding(
                get: { pendingMergeNode != nil },
                set: { if !$0 { pendingMergeNode = nil } }
            )
        ) {
            TextField(
                language.localized(en: "Target tag name", zh: "目标标签名", ja: "統合先のタグ名"),
                text: $mergeTargetText
            )
            Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル"), role: .cancel) {
                pendingMergeNode = nil
            }
            Button(language.localized(en: "Merge", zh: "合并", ja: "統合")) {
                if let node = pendingMergeNode {
                    let target = mergeTargetText
                    pendingMergeNode = nil
                    runVaultTagMutation(
                        .merge(from: node.fullPath, into: target, includeChildren: !node.children.isEmpty),
                        sourceTag: node.fullPath,
                        replacementTag: target
                    )
                }
            }
            .disabled(mergeTargetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            if let node = pendingMergeNode {
                Text(language.localized(
                    en: "Merge #\(node.fullPath) into another tag across \(node.documentCount) note(s). Duplicate tags are cleaned automatically.",
                    zh: "将在 \(node.documentCount) 篇笔记中把 #\(node.fullPath) 合并到目标标签，并自动去重。",
                    ja: "\(node.documentCount) 件のノートで #\(node.fullPath) を別のタグに統合し、重複を自動整理します。"
                ))
            }
        }
        .alert(
            language.localized(en: "Delete Tag from Vault?", zh: "从工作区删除标签？", ja: "ワークスペースからタグを削除しますか？"),
            isPresented: Binding(
                get: { pendingDeleteNode != nil },
                set: { if !$0 { pendingDeleteNode = nil } }
            )
        ) {
            Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル"), role: .cancel) {
                pendingDeleteNode = nil
            }
            Button(language.localized(en: "Delete", zh: "删除", ja: "削除"), role: .destructive) {
                if let node = pendingDeleteNode {
                    pendingDeleteNode = nil
                    runVaultTagMutation(
                        .delete(tag: node.fullPath, includeChildren: !node.children.isEmpty),
                        sourceTag: node.fullPath,
                        replacementTag: nil
                    )
                }
            }
        } message: {
            if let node = pendingDeleteNode {
                Text(language.localized(
                    en: "Remove #\(node.fullPath) from YAML frontmatter and inline text in \(node.documentCount) note(s). This writes directly to your Markdown files.",
                    zh: "将从 \(node.documentCount) 篇笔记的 YAML Frontmatter 和正文中移除 #\(node.fullPath)。此操作会直接更新原 Markdown 文件。",
                    ja: "\(node.documentCount) 件のノートの YAML フロントマターと本文から #\(node.fullPath) を削除します。Markdown ファイルが直接更新されます。"
                ))
            }
        }
    }

    private struct TaskKey: Equatable {
        let rootPath: String?
        let workspaceRevision: UInt64
        let nonce: Int
        let protectedSignature: String
    }

    private func rebuildIndex() async {
        guard let root else {
            index = .empty
            selectedTag = nil
            isLoading = false
            return
        }
        isLoading = true
        let currentProtected = protectedFilePaths
        let built = await Task.detached(priority: .userInitiated) {
            LeafspanTagIndex.build(root: root) { url in
                Self.shouldIncludeFile(url, protectedFilePaths: currentProtected)
            }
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

    private func runVaultTagMutation(
        _ operation: LeafspanVaultTagOperation,
        sourceTag: String,
        replacementTag: String?
    ) {
        guard let root, !isMutatingTag else { return }
        let capturedRoot = root
        isMutatingTag = true
        mutationFeedback = nil
        mutationFeedbackIsError = false
        let currentProtected = protectedFilePaths
        let candidatePaths = index.paths(matchingTag: sourceTag, includeChildren: true)
            .filter { Self.shouldIncludeFile(URL(fileURLWithPath: $0), protectedFilePaths: currentProtected) }
            .sorted()
        let candidateURLs = candidatePaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        let studyLanguage = language.studyLanguage

        Task {
            if let prepare = onPrepareVaultTagMutation,
               let prepareError = await prepare(candidateURLs) {
                let liveRoot = currentWorkspaceRoot?() ?? root
                guard !Task.isCancelled,
                      SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: capturedRoot, currentRoot: liveRoot) else {
                    isMutatingTag = false
                    return
                }
                mutationFeedback = prepareError
                mutationFeedbackIsError = true
                isMutatingTag = false
                return
            }

            let report = await Task.detached(priority: .userInitiated) {
                LeafspanVaultTagMutator.apply(operation, in: capturedRoot, candidatePaths: candidatePaths) { url in
                    Self.shouldIncludeFile(url, protectedFilePaths: currentProtected)
                }
            }.value

            let liveRoot = currentWorkspaceRoot?() ?? root
            guard !Task.isCancelled,
                  SidebarShortNotesView.shouldApplyWorkspaceResult(capturedRoot: capturedRoot, currentRoot: liveRoot) else {
                isMutatingTag = false
                return
            }

            selectedTag = LeafspanVaultTagMutator.rewriteSelectedTag(selectedTag, for: operation)
            mutationFeedback = report.summary(language: studyLanguage)
            mutationFeedbackIsError = report.hasWarnings
            isMutatingTag = false

            if let onVaultTagMutated {
                await onVaultTagMutated(report)
            }
            reloadNonce &+= 1
        }
    }

    private var frontmatterKeyChipsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(frontmatterKeySummaries) { summary in
                    let active = activeFrontmatterFilter?.key == summary.key
                    Button {
                        if active {
                            filterText = ""
                        } else {
                            filterText = "\(summary.key):*"
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tag.square")
                                .font(.system(size: 9.5, weight: .medium))
                            Text(summary.key)
                                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                            Text("\(summary.documentCount)")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(active ? theme.brandAccent.opacity(0.85) : .secondary)
                        }
                        .foregroundStyle(active ? theme.brandAccent : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            active
                                ? theme.brandAccent.opacity(colorScheme == .dark ? 0.22 : 0.13)
                                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                    .accessibilityIdentifier("pks-tags-fm-key-\(summary.key)")
                }
            }
            .padding(.horizontal, 10)
        }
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
                    if isMutatingTag {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text("\(index.tags.count)")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 2)
            }

            if flattenedVisibleNodes.isEmpty {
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
                ForEach(flattenedVisibleNodes) { node in
                    tagTreeRow(node)
                }
            }
        }
    }

    private func tagTreeRow(_ node: LeafspanTagTreeNode) -> some View {
        let active = selectedTag?.lowercased() == node.id
        let hasChildren = !node.children.isEmpty
        let isExpanded = !collapsedTagIDs.contains(node.id)
        let indent = CGFloat(min(node.depth, 5)) * 14

        return LeafspanHoverContainer { isHovered in
            HStack(spacing: 4) {
                if hasChildren {
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            if collapsedTagIDs.contains(node.id) {
                                collapsedTagIDs.remove(node.id)
                            } else {
                                collapsedTagIDs.insert(node.id)
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 14, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pks-sidebar-tag-disclosure-\(node.id)")
                } else {
                    Color.clear.frame(width: 14, height: 1)
                }

                Button {
                    selectedTag = active ? nil : node.fullPath
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: hasChildren ? "number.square" : "number")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(active ? theme.brandAccent : .secondary)
                            .frame(width: 14)
                        Text(node.segment)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? theme.brandAccent : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(node.documentCount)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05),
                                in: Capsule()
                            )
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pks-sidebar-tag-\(node.id)")
            }
            .padding(.leading, 4 + indent)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
            .background(
                active
                    ? theme.brandAccent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                    : (isHovered
                       ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04)
                       : .clear),
                in: RoundedRectangle(cornerRadius: NotesGeometry.selectionCorner)
            )
        }
        .pointingHandCursor()
        .contextMenu { tagTreeContextMenu(for: node) }
    }

    @ViewBuilder
    private func tagTreeContextMenu(for node: LeafspanTagTreeNode) -> some View {
        Button {
            renameTargetText = node.fullPath
            pendingRenameNode = node
        } label: {
            Label(language.localized(en: "Rename Tag…", zh: "重命名标签…", ja: "タグ名を変更…"), systemImage: "pencil")
        }
        .disabled(isMutatingTag)

        Button {
            mergeTargetText = ""
            pendingMergeNode = node
        } label: {
            Label(language.localized(en: "Merge Into Tag…", zh: "合并到其他标签…", ja: "別のタグに統合…"), systemImage: "arrow.triangle.merge")
        }
        .disabled(isMutatingTag)

        Divider()

        Button(role: .destructive) {
            pendingDeleteNode = node
        } label: {
            Label(language.localized(en: "Delete Tag from Vault…", zh: "从工作区删除标签…", ja: "ワークスペースから削除…"), systemImage: "trash")
        }
        .disabled(isMutatingTag)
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
