import LeafspanShared
import SwiftUI

/// Coordinates primary and secondary macOS editor sessions around out-of-band
/// disk link repairs so dirty panes flush before rewriting and open unmodified
/// panes reload immediately instead of overwriting repairs on autosave.
@MainActor
enum MacLinkRepairSessionCoordinator {
    static func prepareForLinkRepair(
        at url: URL,
        expectedRoot: URL?,
        model: NotesModel,
        language: AppLanguage
    ) async -> String? {
        guard let expectedRoot,
              LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else {
            return language.localized(
                en: "The workspace changed before the link could be repaired.",
                zh: "工作区已切换，已取消修复该链接。",
                ja: "リンクを修復する前にワークスペースが切り替わりました。"
            )
        }
        let target = url.standardizedFileURL
        if model.selected?.standardizedFileURL == target, model.isDirty {
            let saved = await model.saveAsync()
            if !saved || model.isDirty {
                return model.message ?? FileTagEditorSessionCoordinator.saveRequiredMessage(for: language)
            }
        }
        for session in model.secondarySessionRegistry.activeSessions() {
            guard session.fileURL?.standardizedFileURL == target, session.isDirty else { continue }
            switch await DocumentSessionPersistence.flush(session) {
            case .saved, .unavailable:
                if session.isDirty {
                    return FileTagEditorSessionCoordinator.saveRequiredMessage(for: language)
                }
            case .failed(let message):
                return message
            }
        }
        guard LeafspanWorkspacePathUtilities.isSamePath(model.root, expectedRoot) else {
            return language.localized(
                en: "The workspace changed before the link could be repaired.",
                zh: "工作区已切换，已取消修复该链接。",
                ja: "リンクを修復する前にワークスペースが切り替わりました。"
            )
        }
        return nil
    }

    static func syncAfterLinkRewrite(
        at url: URL,
        expectedRoot: URL,
        model: NotesModel
    ) async {
        let target = url.standardizedFileURL
        let stdRoot = expectedRoot.standardizedFileURL
        guard LeafspanWorkspacePathUtilities.isSamePath(model.root, stdRoot) else { return }

        LeafspanWorkspaceSearchCache.shared.invalidate(path: target.path)
        model.reloadUnmodifiedNoteIfOpen(at: target, forceIfDirty: false)

        for session in model.secondarySessionRegistry.activeSessions() {
            guard session.fileURL?.standardizedFileURL == target, !session.isDirty else { continue }
            if case .success(let reloaded) = await DocumentSessionPersistence.openSession(
                at: target,
                readingMode: session.readingMode
            ),
               LeafspanWorkspacePathUtilities.isSamePath(model.root, stdRoot),
               session.fileURL?.standardizedFileURL == target,
               !session.isDirty {
                session.reset(
                    to: target,
                    content: reloaded.draft,
                    textEncoding: reloaded.textEncoding,
                    lineEnding: reloaded.lineEnding
                )
            }
        }

        NotificationCenter.default.post(name: .leafspanMacMarkdownDidSave, object: target)
    }
}

/// Broken and ambiguous link diagnostics + inline repair controls for `LocalRelationshipGraphView`.
struct MacLocalGraphLinkIssuesSection: View {
    @Environment(\.notesLanguage) private var language

    let brokenLinks: [LeafspanResolvedLink]
    let ambiguousLinks: [LeafspanResolvedLink]
    let workspaceIndex: LeafspanWorkspaceIndex?
    let root: URL?
    let centerURL: URL?
    var protectedRelativePaths: Set<String> = []
    let theme: NotesTheme
    let onOpenPath: (String) -> Void
    let onOpenLinkTarget: (String) -> Void
    let onCreateMissingNote: (_ sourceRelativePath: String, _ rawTarget: String, _ openCreated: Bool) -> String?
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) async -> String?
    let onError: (String) -> Void

    @State private var showAllBrokenLinks = false
    @State private var showAllAmbiguousLinks = false
    @State private var relinkBrokenItem: LeafspanResolvedLink?
    @State private var relinkQuery = ""
    @State private var isRepairing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !brokenLinks.isEmpty {
                brokenLinksSection
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
            if !ambiguousLinks.isEmpty {
                ambiguousLinksSection
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
        }
        .onChange(of: centerURL?.standardizedFileURL.path) { _, _ in
            showAllBrokenLinks = false
            showAllAmbiguousLinks = false
            relinkBrokenItem = nil
        }
        .onChange(of: brokenLinks) { _, newBroken in
            relinkBrokenItem = LeafspanDocumentLinkRepair.reconciledRelinkTarget(relinkBrokenItem, in: newBroken)
        }
    }

    private var brokenLinksSection: some View {
        let visible = showAllBrokenLinks ? brokenLinks : Array(brokenLinks.prefix(5))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text(language.localized(
                    en: "Broken links (\(brokenLinks.count))",
                    zh: "断链（\(brokenLinks.count)）",
                    ja: "リンク切れ (\(brokenLinks.count))"
                ))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            ForEach(visible) { item in
                brokenLinkRow(item)
            }
            if let relinkItem = relinkBrokenItem, let workspaceIndex {
                inlineRelinkPicker(for: relinkItem, in: workspaceIndex)
            }
            if brokenLinks.count > 5 {
                Button(showAllBrokenLinks
                    ? language.localized(en: "Show fewer", zh: "收起", ja: "折りたたむ")
                    : language.localized(en: "Show all (\(brokenLinks.count))", zh: "展开全部（\(brokenLinks.count)）", ja: "すべて表示 (\(brokenLinks.count))")
                ) {
                    showAllBrokenLinks.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(theme.brandAccent)
                .accessibilityIdentifier("pks-inspector-graph-broken-toggle")
            }
        }
        .accessibilityIdentifier("pks-inspector-graph-broken-links")
    }

    private func brokenLinkRow(_ item: LeafspanResolvedLink) -> some View {
        let canCreate = root.map {
            LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                for: item.link.rawTarget,
                sourceRelativePath: item.sourceRelativePath,
                workspaceRoot: $0
            )
        } ?? false
        let canRelink = LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(
            sourceRelativePath: item.sourceRelativePath
        )
        return HStack(spacing: 6) {
            Text(item.link.rawTarget)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if canRelink {
                Button {
                    if relinkBrokenItem?.id == item.id {
                        relinkBrokenItem = nil
                    } else {
                        relinkBrokenItem = item
                        relinkQuery = LeafspanDocumentLinkRepair.suggestedRelinkQuery(for: item.link)
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 9.5))
                        .foregroundStyle(relinkBrokenItem?.id == item.id ? theme.brandAccent : .secondary)
                }
                .buttonStyle(.plain)
                .help(language.localized(
                    en: "Relink \"\(item.link.rawTarget)\" to existing note",
                    zh: "将「\(item.link.rawTarget)」重新链接到既有笔记",
                    ja: "「\(item.link.rawTarget)」を既存ノートへ再リンク"
                ))
                .accessibilityLabel(language.localized(
                    en: "Relink \"\(item.link.rawTarget)\" to existing note",
                    zh: "将「\(item.link.rawTarget)」重新链接到既有笔记",
                    ja: "「\(item.link.rawTarget)」を既存ノートへ再リンク"
                ))
                .accessibilityIdentifier("pks-inspector-graph-relink-\(item.link.rawTarget)")
            }

            if canCreate {
                Button {
                    _ = onCreateMissingNote(item.sourceRelativePath, item.link.rawTarget, true)
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.brandAccent)
                }
                .buttonStyle(.plain)
                .help(language.localized(
                    en: "Create and open \"\(item.link.rawTarget)\"",
                    zh: "新建并打开「\(item.link.rawTarget)」",
                    ja: "「\(item.link.rawTarget)」を作成して開く"
                ))
                .accessibilityLabel(language.localized(
                    en: "Create and open \"\(item.link.rawTarget)\"",
                    zh: "新建并打开「\(item.link.rawTarget)」",
                    ja: "「\(item.link.rawTarget)」を作成して開く"
                ))
            }
        }
    }

    private func inlineRelinkPicker(for item: LeafspanResolvedLink, in index: LeafspanWorkspaceIndex) -> some View {
        let docs = LeafspanDocumentLinkRepair.relinkCandidates(
            in: index,
            query: relinkQuery,
            limit: 6,
            excludingRelativePaths: protectedRelativePaths
        )

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                TextField(
                    language.localized(en: "Relink to note…", zh: "选择目标笔记…", ja: "リンク先のノートを検索…"),
                    text: $relinkQuery
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10.5))
                Button {
                    relinkBrokenItem = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if docs.isEmpty {
                Text(language.localized(
                    en: "No matching notes found.",
                    zh: "没有找到匹配的笔记。",
                    ja: "一致するノートが見つかりませんでした。"
                ))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            } else {
                ForEach(docs, id: \.relativePath) { doc in
                    Button {
                        guard !isRepairing else { return }
                        isRepairing = true
                        Task { @MainActor in
                            defer { isRepairing = false }
                            if let error = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, doc.relativePath, false) {
                                onError(error)
                            } else {
                                relinkBrokenItem = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: iconName(for: doc.kind))
                                .font(.system(size: 9))
                                .foregroundStyle(theme.brandAccent)
                            Text(doc.title)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(doc.relativePath)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .disabled(isRepairing)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(6)
        .background(theme.brandAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var ambiguousLinksSection: some View {
        let visible = showAllAmbiguousLinks ? ambiguousLinks : Array(ambiguousLinks.prefix(5))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text(language.localized(
                    en: "Ambiguous links (\(ambiguousLinks.count))",
                    zh: "歧义链接（\(ambiguousLinks.count)）",
                    ja: "曖昧なリンク (\(ambiguousLinks.count))"
                ))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Text(language.localized(
                en: "Multiple notes match; open a candidate or apply its folder path.",
                zh: "存在多个同名笔记，可打开候选或一键采用目录路径。",
                ja: "同名のノートが複数あります。候補を開くかパスを適用してください。"
            ))
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            ForEach(visible) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.link.rawTarget)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ForEach(item.ambiguousCandidates, id: \.self) { candidate in
                        if let root {
                            ambiguousCandidateRow(item: item, candidate: candidate, root: root)
                        }
                    }
                }
            }
            if ambiguousLinks.count > 5 {
                Button(showAllAmbiguousLinks
                    ? language.localized(en: "Show fewer", zh: "收起", ja: "折りたたむ")
                    : language.localized(en: "Show all (\(ambiguousLinks.count))", zh: "展开全部（\(ambiguousLinks.count)）", ja: "すべて表示 (\(ambiguousLinks.count))")
                ) {
                    showAllAmbiguousLinks.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(theme.brandAccent)
                .accessibilityIdentifier("pks-inspector-graph-ambiguous-toggle")
            }
        }
        .accessibilityIdentifier("pks-inspector-graph-ambiguous-links")
    }

    private func ambiguousCandidateRow(item: LeafspanResolvedLink, candidate: String, root: URL) -> some View {
        HStack(spacing: 4) {
            Button {
                if let anchorTarget = LocalRelationshipGraphView.candidateLinkTarget(
                    candidateRelativePath: candidate,
                    headingAnchor: item.link.headingAnchor
                ) {
                    onOpenLinkTarget(anchorTarget)
                } else {
                    onOpenPath(root.standardizedFileURL.appendingPathComponent(candidate).path)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.brandAccent)
                    Text(candidate)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .buttonStyle(.plain)
            .help(language.localized(en: "Open \"\(candidate)\"", zh: "打开「\(candidate)」", ja: "「\(candidate)」を開く"))
            .accessibilityLabel(language.localized(en: "Open \"\(candidate)\"", zh: "打开「\(candidate)」", ja: "「\(candidate)」を開く"))
            Spacer(minLength: 4)
            if LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: item.sourceRelativePath) {
                Button {
                    guard !isRepairing else { return }
                    isRepairing = true
                    Task { @MainActor in
                        defer { isRepairing = false }
                        if let error = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, candidate, true) {
                            onError(error)
                        }
                    }
                } label: {
                    Text(language.localized(en: "Use", zh: "采用", ja: "使用"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(theme.brandAccent)
                }
                .disabled(isRepairing)
                .buttonStyle(.plain)
                .help(language.localized(
                    en: "Disambiguate link to \"\(candidate)\"",
                    zh: "将此链接明确指向「\(candidate)」",
                    ja: "リンク先を「\(candidate)」に確定"
                ))
                .accessibilityIdentifier("pks-inspector-graph-disambiguate-\(candidate)")
            }
        }
    }

    private func iconName(for kind: LeafspanIndexedDocumentKind) -> String {
        switch kind {
        case .markdown: return "doc.text"
        case .leafnote: return "scribble.variable"
        case .pdf: return "doc.richtext"
        case .other: return "doc"
        }
    }
}
