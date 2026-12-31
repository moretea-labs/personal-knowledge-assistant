import LeafspanShared
import SwiftUI

/// Vault-wide Link Health diagnostics sheet for macOS (`LINK-01`).
///
/// Surfaces all broken links, ambiguous links, and orphan notes across the
/// workspace with 1-click Open, Relink-to-existing-note, Disambiguate, and
/// Create-missing-note actions.
struct MacVaultLinkHealthSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case broken
        case ambiguous
        case orphans

        var id: String { rawValue }
    }

    @Environment(\.notesLanguage) private var language
    @Environment(\.dismiss) private var dismiss

    let report: LeafspanVaultLinkHealthReport
    let workspaceIndex: LeafspanWorkspaceIndex
    let root: URL
    var protectedRelativePaths: Set<String> = []
    let theme: NotesTheme
    let onOpenPath: (String) -> Void
    var onOpenLinkTarget: ((String) -> Void)? = nil
    let onCreateMissingNote: (_ sourceRelativePath: String, _ rawTarget: String) -> String?
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) async -> String?

    struct TriageState: Equatable {
        var selectedTab: Tab = .broken
        var relinkTarget: LeafspanResolvedLink?
        var relinkSearchQuery = ""
        var actionFeedback: String?
        var actionIsError = false

        mutating func selectTab(_ tab: Tab) {
            selectedTab = tab
            relinkTarget = nil
            relinkSearchQuery = ""
            actionFeedback = nil
            actionIsError = false
        }

        mutating func toggleRelink(for item: LeafspanResolvedLink) {
            if relinkTarget?.id == item.id {
                cancelRelink()
            } else {
                relinkTarget = item
                relinkSearchQuery = LeafspanDocumentLinkRepair.suggestedRelinkQuery(for: item.link)
                actionFeedback = nil
                actionIsError = false
            }
        }

        mutating func cancelRelink() {
            relinkTarget = nil
            relinkSearchQuery = ""
        }

        mutating func clearFeedback() {
            actionFeedback = nil
            actionIsError = false
        }

        mutating func reconcileBrokenLinks(_ brokenLinks: [LeafspanResolvedLink]) {
            relinkTarget = LeafspanDocumentLinkRepair.reconciledRelinkTarget(relinkTarget, in: brokenLinks)
            if relinkTarget == nil {
                relinkSearchQuery = ""
            }
        }

        mutating func recordCreatedMissingNote(
            for item: LeafspanResolvedLink,
            error: String?,
            successMessage: String
        ) {
            if let error {
                actionFeedback = error
                actionIsError = true
            } else {
                if relinkTarget?.id == item.id {
                    cancelRelink()
                }
                actionFeedback = successMessage
                actionIsError = false
            }
        }

        mutating func recordRewriteOutcome(
            error: String?,
            successMessage: String,
            clearRelinkTarget: Bool
        ) {
            if let error {
                actionFeedback = error
                actionIsError = true
            } else {
                if clearRelinkTarget {
                    cancelRelink()
                }
                actionFeedback = successMessage
                actionIsError = false
            }
        }
    }

    @State private var triage = TriageState()
    @State private var filterQuery = ""
    @State private var isRepairing = false

    private var filteredBroken: [LeafspanResolvedLink] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return report.brokenLinks }
        return report.brokenLinks.filter {
            $0.sourceRelativePath.lowercased().contains(q)
                || $0.link.rawTarget.lowercased().contains(q)
        }
    }

    private var filteredAmbiguous: [LeafspanResolvedLink] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return report.ambiguousLinks }
        return report.ambiguousLinks.filter {
            $0.sourceRelativePath.lowercased().contains(q)
                || $0.link.rawTarget.lowercased().contains(q)
                || $0.ambiguousCandidates.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var filteredOrphans: [LeafspanIndexedDocument] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return report.orphanDocuments }
        return report.orphanDocuments.filter {
            $0.title.lowercased().contains(q)
                || $0.relativePath.lowercased().contains(q)
        }
    }

    private var relinkCandidates: [LeafspanIndexedDocument] {
        LeafspanDocumentLinkRepair.relinkCandidates(
            in: workspaceIndex,
            query: triage.relinkSearchQuery,
            limit: 24,
            excludingRelativePaths: protectedRelativePaths
        )
    }

    private var isFilterActive: Bool {
        !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    nonisolated static func emptyStateTitle(
        for tab: Tab,
        isFiltered: Bool,
        language: AppLanguage
    ) -> String {
        switch (tab, isFiltered) {
        case (.broken, false):
            return language.localized(en: "No broken links", zh: "没有发现断链", ja: "リンク切れはありません")
        case (.broken, true):
            return language.localized(en: "No matching broken links", zh: "没有匹配的断链", ja: "一致するリンク切れはありません")
        case (.ambiguous, false):
            return language.localized(en: "No ambiguous links", zh: "没有发现歧义链接", ja: "曖昧なリンクはありません")
        case (.ambiguous, true):
            return language.localized(en: "No matching ambiguous links", zh: "没有匹配的歧义链接", ja: "一致する曖昧なリンクはありません")
        case (.orphans, false):
            return language.localized(en: "No orphan notes", zh: "没有孤立笔记", ja: "孤立ノートはありません")
        case (.orphans, true):
            return language.localized(en: "No matching orphan notes", zh: "没有匹配的孤立笔记", ja: "一致する孤立ノートはありません")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.localized(en: "Vault Link Health", zh: "工作区链接健康", ja: "ボールトのリンク健全性"))
                        .font(.headline)
                    Text(language.localized(
                        en: "\(report.totalDocuments) documents scanned",
                        zh: "已扫描 \(report.totalDocuments) 篇文档",
                        ja: "\(report.totalDocuments) 件のドキュメントをスキャン"
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(language.localized(en: "Done", zh: "完成", ja: "完了")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pks-link-health-done")
            }

            HStack(spacing: 8) {
                tabPill(
                    .broken,
                    icon: "exclamationmark.triangle",
                    label: language.localized(en: "Broken", zh: "断链", ja: "リンク切れ"),
                    count: report.brokenLinks.count,
                    tint: .orange
                )
                tabPill(
                    .ambiguous,
                    icon: "arrow.triangle.branch",
                    label: language.localized(en: "Ambiguous", zh: "歧义", ja: "曖昧"),
                    count: report.ambiguousLinks.count,
                    tint: .orange
                )
                tabPill(
                    .orphans,
                    icon: "circle.dotted",
                    label: language.localized(en: "Orphans", zh: "孤立笔记", ja: "孤立ノート"),
                    count: report.orphanDocuments.count,
                    tint: .secondary
                )
                Spacer(minLength: 0)
            }

            TextField(
                language.localized(en: "Filter by note or target…", zh: "按笔记或链接目标筛选…", ja: "ノートやリンク先で絞り込み…"),
                text: $filterQuery
            )
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("pks-link-health-filter")

            if let actionFeedback = triage.actionFeedback {
                HStack(spacing: 6) {
                    Image(systemName: triage.actionIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(triage.actionIsError ? .red : .green)
                    Text(actionFeedback)
                        .font(.caption)
                        .foregroundStyle(triage.actionIsError ? .red : .secondary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        triage.clearFeedback()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(language.localized(en: "Dismiss", zh: "关闭提示", ja: "閉じる"))
                    .accessibilityLabel(language.localized(en: "Dismiss", zh: "关闭提示", ja: "閉じる"))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        switch triage.selectedTab {
                        case .broken:
                            if filteredBroken.isEmpty {
                                emptyState(
                                    icon: isFilterActive ? "magnifyingglass" : "checkmark.seal",
                                    title: Self.emptyStateTitle(for: .broken, isFiltered: isFilterActive, language: language)
                                )
                            } else {
                                ForEach(filteredBroken) { item in
                                    brokenRow(item)
                                        .id(item.id)
                                }
                            }
                        case .ambiguous:
                            if filteredAmbiguous.isEmpty {
                                emptyState(
                                    icon: isFilterActive ? "magnifyingglass" : "checkmark.seal",
                                    title: Self.emptyStateTitle(for: .ambiguous, isFiltered: isFilterActive, language: language)
                                )
                            } else {
                                ForEach(filteredAmbiguous) { item in
                                    ambiguousRow(item)
                                }
                            }
                        case .orphans:
                            if filteredOrphans.isEmpty {
                                emptyState(
                                    icon: isFilterActive ? "magnifyingglass" : "checkmark.seal",
                                    title: Self.emptyStateTitle(for: .orphans, isFiltered: isFilterActive, language: language)
                                )
                            } else {
                                ForEach(filteredOrphans, id: \.relativePath) { doc in
                                    orphanRow(doc)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onChange(of: triage.relinkTarget?.id) { _, newID in
                    guard let newID else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 520, minHeight: 440)
        .onAppear {
            if report.brokenLinks.isEmpty && !report.ambiguousLinks.isEmpty {
                triage.selectedTab = .ambiguous
            } else if report.brokenLinks.isEmpty && report.ambiguousLinks.isEmpty && !report.orphanDocuments.isEmpty {
                triage.selectedTab = .orphans
            }
        }
        .onChange(of: report.brokenLinks) { _, newBroken in
            triage.reconcileBrokenLinks(newBroken)
        }
    }

    private func tabPill(_ tab: Tab, icon: String, label: String, count: Int, tint: Color) -> some View {
        let isSelected = triage.selectedTab == tab
        return Button {
            triage.selectTab(tab)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? theme.brandAccent : tint)
                Text(label)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule().fill(isSelected ? theme.brandAccent.opacity(0.18) : Color.secondary.opacity(0.14))
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? theme.brandAccent.opacity(0.12) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? theme.brandAccent.opacity(0.45) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pks-link-health-tab-\(tab.rawValue)")
    }

    private func openContainedPath(_ relativePath: String, headingAnchor: String? = nil) {
        guard let url = LeafspanDocumentLinkGraphLayout.containedDocumentURL(
            forRelativePath: relativePath,
            in: root
        ) else { return }
        if let onOpenLinkTarget,
           let anchorTarget = LocalRelationshipGraphView.candidateLinkTarget(
               candidateRelativePath: relativePath,
               headingAnchor: headingAnchor
           ) {
            onOpenLinkTarget(anchorTarget)
        } else {
            onOpenPath(url.path)
        }
        dismiss()
    }

    private func brokenRow(_ item: LeafspanResolvedLink) -> some View {
        let canCreate = LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
            for: item.link.rawTarget,
            sourceRelativePath: item.sourceRelativePath,
            workspaceRoot: root
        )
        let canRelink = LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(
            sourceRelativePath: item.sourceRelativePath
        )
        let isRelinking = canRelink && triage.relinkTarget?.id == item.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.link.rawTarget)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                    Button {
                        openContainedPath(item.sourceRelativePath)
                    } label: {
                        Text(item.sourceRelativePath)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .buttonStyle(.plain)
                    .help(language.localized(
                        en: "Open \"\(item.sourceRelativePath)\"",
                        zh: "打开「\(item.sourceRelativePath)」",
                        ja: "「\(item.sourceRelativePath)」を開く"
                    ))
                    .accessibilityLabel(language.localized(
                        en: "Open \"\(item.sourceRelativePath)\"",
                        zh: "打开「\(item.sourceRelativePath)」",
                        ja: "「\(item.sourceRelativePath)」を開く"
                    ))
                }
                Spacer(minLength: 8)
                if canRelink {
                    Button {
                        triage.toggleRelink(for: item)
                    } label: {
                        Text(language.localized(en: "Relink…", zh: "重新链接…", ja: "再リンク…"))
                            .font(.system(size: 11, weight: isRelinking ? .semibold : .medium))
                            .foregroundStyle(isRelinking ? theme.brandAccent : .primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isRelinking ? theme.brandAccent.opacity(0.16) : Color.secondary.opacity(0.12))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(isRelinking ? theme.brandAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                            )
                    }
                    .disabled(isRepairing)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pks-link-health-relink-\(item.link.rawTarget)")
                }

                if canCreate {
                    Button(language.localized(en: "Create", zh: "新建", ja: "作成")) {
                        guard !isRepairing else { return }
                        let error = onCreateMissingNote(item.sourceRelativePath, item.link.rawTarget)
                        triage.recordCreatedMissingNote(
                            for: item,
                            error: error,
                            successMessage: language.localized(
                                en: "Created note for \"\(item.link.rawTarget)\"",
                                zh: "已新建笔记「\(item.link.rawTarget)」",
                                ja: "「\(item.link.rawTarget)」を作成しました"
                            )
                        )
                    }
                    .disabled(isRepairing)
                    .controlSize(.small)
                    .accessibilityIdentifier("pks-link-health-create-\(item.link.rawTarget)")
                }
            }

            if isRelinking {
                relinkPickerCard(for: item)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isRelinking ? theme.brandAccent.opacity(0.32) : Color.clear, lineWidth: 1)
        )
    }

    private func ambiguousRow(_ item: LeafspanResolvedLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.link.rawTarget)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Spacer()
                Button {
                    openContainedPath(item.sourceRelativePath)
                } label: {
                    Text(item.sourceRelativePath)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help(language.localized(
                    en: "Open \"\(item.sourceRelativePath)\"",
                    zh: "打开「\(item.sourceRelativePath)」",
                    ja: "「\(item.sourceRelativePath)」を開く"
                ))
                .accessibilityLabel(language.localized(
                    en: "Open \"\(item.sourceRelativePath)\"",
                    zh: "打开「\(item.sourceRelativePath)」",
                    ja: "「\(item.sourceRelativePath)」を開く"
                ))
            }
            ForEach(item.ambiguousCandidates, id: \.self) { candidate in
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.caption)
                        .foregroundStyle(theme.brandAccent)
                    Text(candidate)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: item.sourceRelativePath) {
                        Button(language.localized(en: "Use", zh: "采用此路径", ja: "このパスを使用")) {
                            guard !isRepairing else { return }
                            isRepairing = true
                            Task { @MainActor in
                                defer { isRepairing = false }
                                let error = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, candidate, true)
                                triage.recordRewriteOutcome(
                                    error: error,
                                    successMessage: language.localized(
                                        en: "Updated link to \"\(candidate)\"",
                                        zh: "已将链接指向「\(candidate)」",
                                        ja: "リンク先を「\(candidate)」に更新しました"
                                    ),
                                    clearRelinkTarget: false
                                )
                            }
                        }
                        .disabled(isRepairing)
                        .controlSize(.small)
                    }
                    Button(language.localized(en: "Open", zh: "打开", ja: "開く")) {
                        openContainedPath(candidate, headingAnchor: item.link.headingAnchor)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func orphanRow(_ doc: LeafspanIndexedDocument) -> some View {
        HStack(spacing: 8) {
            Image(systemName: doc.kind == .leafnote ? "scribble.variable" : "doc.text")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(doc.relativePath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button(language.localized(en: "Open", zh: "打开", ja: "開く")) {
                openContainedPath(doc.relativePath)
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func relinkPickerCard(for item: LeafspanResolvedLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.localized(
                    en: "Relink \"\(item.link.rawTarget)\" to existing note:",
                    zh: "将「\(item.link.rawTarget)」重新链接到既有笔记：",
                    ja: "「\(item.link.rawTarget)」を既存ノートへ再リンク："
                ))
                .font(.caption.weight(.semibold))
                Spacer()
                Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")) {
                    triage.cancelRelink()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("pks-link-health-relink-cancel")
            }
            TextField(
                language.localized(en: "Search existing notes…", zh: "搜索既有笔记…", ja: "既存ノートを検索…"),
                text: $triage.relinkSearchQuery
            )
            .textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if relinkCandidates.isEmpty {
                        Text(language.localized(
                            en: "No matching notes found.",
                            zh: "没有找到匹配的笔记。",
                            ja: "一致するノートが見つかりませんでした。"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                    } else {
                        ForEach(relinkCandidates, id: \.relativePath) { doc in
                            Button {
                                guard !isRepairing else { return }
                                isRepairing = true
                                Task { @MainActor in
                                    defer { isRepairing = false }
                                    let error = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, doc.relativePath, false)
                                    triage.recordRewriteOutcome(
                                        error: error,
                                        successMessage: language.localized(
                                            en: "Relinked \"\(item.link.rawTarget)\" → \"\(doc.title)\"",
                                            zh: "已将「\(item.link.rawTarget)」重新链接至「\(doc.title)」",
                                            ja: "「\(item.link.rawTarget)」を「\(doc.title)」に再リンクしました"
                                        ),
                                        clearRelinkTarget: true
                                    )
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: doc.kind == .leafnote ? "scribble.variable" : "doc.text")
                                        .font(.caption2)
                                        .foregroundStyle(theme.brandAccent)
                                    Text(doc.title)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(doc.relativePath)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .disabled(isRepairing)
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxHeight: 130)
        }
        .padding(10)
        .background(theme.brandAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.brandAccent.opacity(0.28), lineWidth: 1)
        )
    }

    private func emptyState(icon: String, title: String) -> some View {
        HStack {
            Spacer()
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 32)
            Spacer()
        }
    }
}
