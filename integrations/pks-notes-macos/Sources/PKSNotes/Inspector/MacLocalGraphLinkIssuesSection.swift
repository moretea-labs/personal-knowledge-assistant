import LeafspanShared
import SwiftUI

/// Broken and ambiguous link diagnostics + inline repair controls for `LocalRelationshipGraphView`.
struct MacLocalGraphLinkIssuesSection: View {
    @Environment(\.notesLanguage) private var language

    let brokenLinks: [LeafspanResolvedLink]
    let ambiguousLinks: [LeafspanResolvedLink]
    let workspaceIndex: LeafspanWorkspaceIndex?
    let root: URL?
    let centerURL: URL?
    let theme: NotesTheme
    let onOpenPath: (String) -> Void
    let onOpenLinkTarget: (String) -> Void
    let onCreateMissingNote: (_ sourceRelativePath: String, _ rawTarget: String, _ openCreated: Bool) -> String?
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) -> String?
    let onError: (String) -> Void

    @State private var showAllBrokenLinks = false
    @State private var showAllAmbiguousLinks = false
    @State private var relinkBrokenItem: LeafspanResolvedLink?
    @State private var relinkQuery = ""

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
        let sourceURL = root.map { $0.standardizedFileURL.appendingPathComponent(item.sourceRelativePath) } ?? centerURL
        let canCreate = root != nil && sourceURL != nil && LeafspanBrokenLinkNoteCreator.proposedNoteURL(
            for: item.link.rawTarget,
            relativeTo: sourceURL!,
            workspaceRoot: root!
        ) != nil
        return HStack(spacing: 6) {
            Text(item.link.rawTarget)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Button {
                if relinkBrokenItem?.id == item.id {
                    relinkBrokenItem = nil
                } else {
                    relinkBrokenItem = item
                    relinkQuery = URL(fileURLWithPath: item.link.targetPathComponent)
                        .deletingPathExtension()
                        .lastPathComponent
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
        let q = relinkQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let docs: [LeafspanIndexedDocument] = q.isEmpty
            ? Array(index.allDocuments.sorted { $0.relativePath < $1.relativePath }.prefix(6))
            : index.search(query: q, limit: 6).compactMap { index.document(at: $0.relativePath) }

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
            ForEach(docs, id: \.relativePath) { doc in
                Button {
                    if let error = onRewriteLink(item.sourceRelativePath, item.link.rawTarget, doc.relativePath, false) {
                        onError(error)
                    } else {
                        relinkBrokenItem = nil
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
                .buttonStyle(.plain)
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
            Button {
                if let error = onRewriteLink(item.sourceRelativePath, item.link.rawTarget, candidate, true) {
                    onError(error)
                }
            } label: {
                Text(language.localized(en: "Use", zh: "采用", ja: "使用"))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.brandAccent)
            }
            .buttonStyle(.plain)
            .help(language.localized(
                en: "Disambiguate link to \"\(candidate)\"",
                zh: "将此链接明确指向「\(candidate)」",
                ja: "リンク先を「\(candidate)」に確定"
            ))
            .accessibilityIdentifier("pks-inspector-graph-disambiguate-\(candidate)")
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
