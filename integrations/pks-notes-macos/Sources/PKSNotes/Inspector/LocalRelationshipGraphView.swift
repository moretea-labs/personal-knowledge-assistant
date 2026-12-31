import LeafspanShared
import SwiftUI

/// Cross-document link graph rendered at the top of the macOS Inspector Relationships tab (`LINK-01`).
///
/// Powered by `LeafspanWorkspaceIndex` and `LeafspanDocumentLinkGraphBuilder`:
/// - Real document references only (outgoing, incoming, bidirectional; no fake tag/AI edges)
/// - Multi-hop on-demand node expansion (`expandedPaths`)
/// - Workspace search-to-locate (`locateQuery`)
/// - Explicit broken-link diagnostics without creating fake graph nodes
struct LocalRelationshipGraphView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let centerURL: URL?
    let centerTitle: String
    let root: URL?
    let outgoingLinks: [RelationshipLinkPresentation]
    let backlinks: [NoteBacklink]
    let theme: NotesTheme
    let onOpenPath: (String) -> Void
    let onOpenLinkTarget: (String) -> Void
    var protectedFilePaths: Set<String> = []
    var centerMarkdown: String? = nil
    var onBeginLinkRepair: ((String) -> Void)? = nil
    var onApplyActiveDraftEdit: ((String) -> Void)? = nil
    var onPrepareDiskLinkRepair: ((_ targetURL: URL, _ expectedRoot: URL) async -> String?)? = nil
    var onSyncAfterDiskLinkRepair: ((_ targetURL: URL, _ expectedRoot: URL) async -> Void)? = nil
    var onWorkspaceMutated: (() -> Void)? = nil

    @State private var workspaceIndex: LeafspanWorkspaceIndex?
    @State private var expandedPaths: Set<String> = []
    @State private var focusedRelativePath: String?
    @State private var hoveredNodeID: String?
    @State private var showLocateSearch = false
    @State private var locateQuery = ""
    @State private var brokenLinkCreationError: String?
    @State private var showLinkHealthSheet = false

    nonisolated static func resolvedCenterURL(
        inspectedDocumentURL: URL?,
        inspectedPDFURL: URL?,
        selectedURL: URL?
    ) -> URL? {
        inspectedDocumentURL ?? inspectedPDFURL ?? selectedURL
    }

    nonisolated static func canvasPoint(for normalized: CGPoint, in size: CGSize) -> CGPoint {
        LeafspanDocumentLinkGraphLayout.canvasPoint(for: normalized, in: size)
    }

    nonisolated static func shouldShowSection(
        graph: LeafspanDocumentLinkGraph?,
        showLocateSearch: Bool,
        hasFocusedOverride: Bool,
        hasBrokenLinkError: Bool
    ) -> Bool {
        if let graph, !graph.isEmpty {
            return true
        }
        return graph != nil && (showLocateSearch || hasFocusedOverride || hasBrokenLinkError)
    }

    nonisolated static func candidateLinkTarget(
        candidateRelativePath: String,
        headingAnchor: String?
    ) -> String? {
        guard let anchor = headingAnchor, !anchor.isEmpty else { return nil }
        return "\(candidateRelativePath)#\(anchor)"
    }

    nonisolated static func protectedRelativePaths(
        for protectedFilePaths: Set<String>,
        workspaceRoot: URL?
    ) -> Set<String> {
        guard let workspaceRoot, !protectedFilePaths.isEmpty else { return [] }
        var result: Set<String> = []
        for path in protectedFilePaths where !path.isEmpty {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            if let rel = LeafspanDocumentLinkGraphLayout.relativePath(of: url, in: workspaceRoot) {
                result.insert(LeafspanWorkspaceIndex.normalizeRelativePath(rel))
            }
        }
        return result
    }

    private var protectedRelativePaths: Set<String> {
        Self.protectedRelativePaths(for: protectedFilePaths, workspaceRoot: root)
    }

    private var protectedSignature: String {
        protectedFilePaths.sorted().joined(separator: "\n")
    }

    private var activeCenterRelativePath: String? {
        if let focusedRelativePath { return focusedRelativePath }
        guard let root, let centerURL else { return nil }
        return LeafspanDocumentLinkGraphLayout.relativePath(of: centerURL, in: root)
    }

    private var documentGraph: LeafspanDocumentLinkGraph? {
        guard let workspaceIndex,
              let root,
              workspaceIndex.workspaceRootPath == root.standardizedFileURL.path,
              let centerPath = activeCenterRelativePath else {
            return nil
        }
        return LeafspanDocumentLinkGraphBuilder.build(
            from: workspaceIndex,
            centeredAt: centerPath,
            expandedPaths: expandedPaths,
            maxNodes: 28,
            protectedRelativePaths: protectedRelativePaths
        )
    }

    private var locateHits: [LeafspanIndexSearchHit] {
        guard showLocateSearch, let workspaceIndex else { return [] }
        let trimmed = locateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: workspaceIndex,
            query: trimmed,
            limit: 6,
            excludingRelativePaths: protectedRelativePaths
        )
    }

    private var vaultHealthReport: LeafspanVaultLinkHealthReport? {
        guard let workspaceIndex else { return nil }
        return LeafspanDocumentLinkGraphBuilder.vaultLinkHealth(
            from: workspaceIndex,
            protectedRelativePaths: protectedRelativePaths
        )
    }

    private func applyCenterDraftOverlay(to index: LeafspanWorkspaceIndex) -> LeafspanWorkspaceIndex {
        guard let root, let centerURL, let centerMarkdown else { return index }
        if let rel = LeafspanDocumentLinkGraphLayout.relativePath(of: centerURL, in: root),
           protectedRelativePaths.contains(LeafspanWorkspaceIndex.normalizeRelativePath(rel)) {
            return index
        }
        return LeafspanDocumentLinkGraphBuilder.overlayingMarkdownDraft(
            into: index,
            workspaceRoot: root,
            fileURL: centerURL,
            markdown: centerMarkdown
        )
    }

    private func protectedLinkRepairError(sourceRelativePath: String, targetRelativePath: String) -> String? {
        let blocked = protectedRelativePaths
        guard blocked.contains(sourceRelativePath)
            || blocked.contains(LeafspanWorkspaceIndex.normalizeRelativePath(targetRelativePath)) else {
            return nil
        }
        return language.localized(
            en: "Unlock protected notes to repair links.",
            zh: "请先解锁受保护笔记后再修复链接。",
            ja: "リンクを修復するには保護されたノートのロックを解除してください。"
        )
    }

    private func rewriteLink(
        sourceRelativePath: String,
        rawTarget: String,
        targetRelativePath: String,
        preferFolderQualified: Bool
    ) async -> String? {
        guard let root else { return nil }
        let capturedRoot = root.standardizedFileURL
        let normalizedSource = LeafspanWorkspaceIndex.normalizeRelativePath(sourceRelativePath)
        if let blockedError = protectedLinkRepairError(sourceRelativePath: normalizedSource, targetRelativePath: targetRelativePath) {
            return blockedError
        }
        let centerRel = centerURL.flatMap { LeafspanDocumentLinkGraphLayout.relativePath(of: $0, in: capturedRoot) }
        if let centerRel,
           centerRel == normalizedSource,
           let centerMarkdown,
           let onApplyActiveDraftEdit {
            guard let rewritten = LeafspanDocumentLinkRepair.retargetLink(
                in: centerMarkdown,
                matchingRawTarget: rawTarget,
                toRelativePath: targetRelativePath,
                sourceRelativePath: normalizedSource,
                index: workspaceIndex,
                preferFolderQualified: preferFolderQualified
            ) else {
                return language.localized(
                    en: "Could not locate link \"\(rawTarget)\" in the current draft.",
                    zh: "未能在当前草稿中找到链接「\(rawTarget)」。",
                    ja: "現在の下書き内にリンク「\(rawTarget)」が見つかりませんでした。"
                )
            }
            onApplyActiveDraftEdit(rewritten.markdown)
            if let existing = workspaceIndex, let centerURL {
                workspaceIndex = LeafspanDocumentLinkGraphBuilder.overlayingMarkdownDraft(
                    into: existing,
                    workspaceRoot: capturedRoot,
                    fileURL: centerURL,
                    markdown: rewritten.markdown
                )
            }
            onWorkspaceMutated?()
            brokenLinkCreationError = nil
            return nil
        }

        guard let sourceURL = LeafspanDocumentLinkGraphLayout.containedDocumentURL(
            forRelativePath: normalizedSource,
            in: capturedRoot
        ) else {
            return language.localized(
                en: "Could not locate link \"\(rawTarget)\" in \(normalizedSource).",
                zh: "未能在 \(normalizedSource) 中找到链接「\(rawTarget)」。",
                ja: "\(normalizedSource) 内にリンク「\(rawTarget)」が見つかりませんでした。"
            )
        }
        if let onPrepareDiskLinkRepair,
           let error = await onPrepareDiskLinkRepair(sourceURL, capturedRoot) {
            return error
        }
        guard let currentRoot = self.root,
              LeafspanWorkspacePathUtilities.isSamePath(currentRoot, capturedRoot) else {
            return language.localized(
                en: "The workspace changed before the link could be repaired.",
                zh: "工作区已切换，已取消修复该链接。",
                ja: "リンクを修復する前にワークスペースが切り替わりました。"
            )
        }
        let currentIndex = workspaceIndex
        do {
            guard let rewritten = try LeafspanDocumentLinkRepair.rewriteLinkInFile(
                at: sourceURL,
                workspaceRoot: capturedRoot,
                matchingRawTarget: rawTarget,
                toRelativePath: targetRelativePath,
                index: currentIndex,
                preferFolderQualified: preferFolderQualified
            ) else {
                return language.localized(
                    en: "Could not locate link \"\(rawTarget)\" in \(normalizedSource).",
                    zh: "未能在 \(normalizedSource) 中找到链接「\(rawTarget)」。",
                    ja: "\(normalizedSource) 内にリンク「\(rawTarget)」が見つかりませんでした。"
                )
            }
            if let onSyncAfterDiskLinkRepair {
                await onSyncAfterDiskLinkRepair(sourceURL, capturedRoot)
            }
            if let existing = self.workspaceIndex {
                self.workspaceIndex = existing.overlayingMarkdownDraft(
                    relativePath: normalizedSource,
                    markdown: rewritten.markdown
                )
            }
            onWorkspaceMutated?()
            brokenLinkCreationError = nil
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func createMissingNoteOnDisk(
        sourceRelativePath: String,
        rawTarget: String,
        in root: URL?,
        language: AppLanguage
    ) -> (createdURL: URL?, errorMessage: String?) {
        guard let root,
              let sourceURL = LeafspanDocumentLinkGraphLayout.containedDocumentURL(
                  forRelativePath: sourceRelativePath,
                  in: root
              ) else {
            return (nil, language.localized(
                en: "Could not locate source note for \"\(rawTarget)\".",
                zh: "未能在工作区中定位来源笔记以创建「\(rawTarget)」。",
                ja: "「\(rawTarget)」を作成する元のノートが見つかりませんでした。"
            ))
        }
        do {
            let created = try LeafspanBrokenLinkNoteCreator.createMissingNote(
                for: rawTarget,
                relativeTo: sourceURL,
                workspaceRoot: root
            )
            return (created, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    nonisolated static func resolvedInlineCreationError(
        current: String?,
        outcomeError: String?,
        reportErrorInline: Bool
    ) -> String? {
        guard reportErrorInline else { return current }
        return outcomeError
    }

    private func createMissingNote(
        sourceRelativePath: String,
        rawTarget: String,
        openCreated: Bool,
        reportErrorInline: Bool = true
    ) -> String? {
        let outcome = Self.createMissingNoteOnDisk(
            sourceRelativePath: sourceRelativePath,
            rawTarget: rawTarget,
            in: root,
            language: language
        )
        if let created = outcome.createdURL {
            brokenLinkCreationError = Self.resolvedInlineCreationError(
                current: brokenLinkCreationError,
                outcomeError: nil,
                reportErrorInline: reportErrorInline
            )
            if let root,
               let existing = workspaceIndex,
               let createdRel = LeafspanDocumentLinkGraphLayout.relativePath(of: created, in: root) {
                let starter = "# \(created.deletingPathExtension().lastPathComponent)\n\n"
                workspaceIndex = existing.overlayingMarkdownDraft(relativePath: createdRel, markdown: starter)
            }
            onWorkspaceMutated?()
            if openCreated {
                onOpenPath(created.path)
            }
            return nil
        }
        let message = outcome.errorMessage ?? language.localized(
            en: "Could not create missing note.",
            zh: "无法新建缺失笔记。",
            ja: "不足しているノートを作成できませんでした。"
        )
        brokenLinkCreationError = Self.resolvedInlineCreationError(
            current: brokenLinkCreationError,
            outcomeError: message,
            reportErrorInline: reportErrorInline
        )
        return message
    }

    private var refreshTaskID: String {
        let rootKey = root?.standardizedFileURL.path ?? ""
        let centerKey = centerURL?.standardizedFileURL.path ?? ""
        return "\(rootKey)|\(centerKey)|\(outgoingLinks.count)|\(backlinks.count)|\(protectedSignature)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let graph = documentGraph,
               Self.shouldShowSection(
                graph: graph,
                showLocateSearch: showLocateSearch,
                hasFocusedOverride: focusedRelativePath != nil,
                hasBrokenLinkError: brokenLinkCreationError != nil
               ) {
                headerRow(for: graph)
                    .padding(.horizontal, 14)

                if showLocateSearch {
                    locateSearchBar
                        .padding(.horizontal, 10)
                }

                if !graph.nodes.isEmpty {
                    graphCard(graph)
                        .padding(.horizontal, 10)
                } else if focusedRelativePath != nil || showLocateSearch {
                    Text(language.localized(
                        en: "No linked documents for this focus",
                        zh: "当前聚焦文档暂无关联链接",
                        ja: "このフォーカスにはリンクされたドキュメントがありません"
                    ))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }

                if !graph.nodes.isEmpty {
                    legendRow(for: graph)
                        .padding(.horizontal, 14)
                }

                if !graph.brokenLinks.isEmpty || !graph.ambiguousLinks.isEmpty {
                    MacLocalGraphLinkIssuesSection(
                        brokenLinks: graph.brokenLinks,
                        ambiguousLinks: graph.ambiguousLinks,
                        workspaceIndex: workspaceIndex,
                        root: root,
                        centerURL: centerURL,
                        protectedRelativePaths: protectedRelativePaths,
                        theme: theme,
                        onOpenPath: onOpenPath,
                        onOpenLinkTarget: onOpenLinkTarget,
                        onCreateMissingNote: { src, raw, open in createMissingNote(sourceRelativePath: src, rawTarget: raw, openCreated: open) },
                        onRewriteLink: { src, raw, target, prefer in await rewriteLink(sourceRelativePath: src, rawTarget: raw, targetRelativePath: target, preferFolderQualified: prefer) },
                        onError: { brokenLinkCreationError = $0 }
                    )
                }

                if let brokenLinkCreationError {
                    HStack(spacing: 6) {
                        Text(brokenLinkCreationError)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.red)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button {
                            self.brokenLinkCreationError = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(language.localized(
                            en: "Dismiss error",
                            zh: "关闭错误提示",
                            ja: "エラーを閉じる"
                        ))
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
                }
            }
        }
        .onChange(of: centerURL?.standardizedFileURL.path) { _, _ in
            focusedRelativePath = nil
            expandedPaths.removeAll()
            brokenLinkCreationError = nil
            if let existing = workspaceIndex {
                workspaceIndex = applyCenterDraftOverlay(to: existing)
            }
        }
        .onChange(of: centerMarkdown) { _, _ in
            if let existing = workspaceIndex {
                workspaceIndex = applyCenterDraftOverlay(to: existing)
            }
        }
        .onChange(of: protectedFilePaths) { _, _ in
            let blocked = protectedRelativePaths
            if let focused = focusedRelativePath,
               blocked.contains(LeafspanWorkspaceIndex.normalizeRelativePath(focused)) {
                focusedRelativePath = nil
            }
            expandedPaths = expandedPaths.filter {
                !blocked.contains(LeafspanWorkspaceIndex.normalizeRelativePath($0))
            }
        }
        .task(id: refreshTaskID) {
            guard let root else {
                workspaceIndex = nil
                return
            }
            let targetRoot = root.standardizedFileURL
            let currentProtected = protectedFilePaths
            let rebuilt = await Task.detached(priority: .utility) {
                LeafspanWorkspaceIndex.rebuild(
                    workspaceRoot: targetRoot,
                    protectedFilePaths: currentProtected
                )
            }.value
            guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(root, targetRoot) else { return }
            workspaceIndex = applyCenterDraftOverlay(to: rebuilt)
        }
        .sheet(isPresented: $showLinkHealthSheet) {
            if let workspaceIndex, let root, let report = vaultHealthReport {
                MacVaultLinkHealthSheet(
                    report: report,
                    workspaceIndex: workspaceIndex,
                    root: root,
                    protectedRelativePaths: protectedRelativePaths,
                    theme: theme,
                    onOpenPath: onOpenPath,
                    onOpenLinkTarget: onOpenLinkTarget,
                    onCreateMissingNote: { sourceRel, rawTarget in
                        createMissingNote(
                            sourceRelativePath: sourceRel,
                            rawTarget: rawTarget,
                            openCreated: false,
                            reportErrorInline: false
                        )
                    },
                    onRewriteLink: { sourceRel, rawTarget, targetRel, preferFolder in
                        await rewriteLink(
                            sourceRelativePath: sourceRel,
                            rawTarget: rawTarget,
                            targetRelativePath: targetRel,
                            preferFolderQualified: preferFolder
                        )
                    }
                )
            }
        }
    }

    private func headerRow(for graph: LeafspanDocumentLinkGraph) -> some View {
        let neighborCount = max(0, graph.nodes.count - 1)
        return HStack(spacing: 6) {
            Text(language.localized(en: "Link Graph", zh: "文档链图", ja: "リンクグラフ"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !expandedPaths.isEmpty || focusedRelativePath != nil {
                Button(language.localized(en: "Reset", zh: "重置", ja: "リセット")) {
                    expandedPaths.removeAll()
                    focusedRelativePath = nil
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.brandAccent)
            }
            Button {
                showLinkHealthSheet = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: (vaultHealthReport?.issueCount ?? 0) > 0 ? "exclamationmark.shield" : "checkmark.shield")
                        .font(.system(size: 10.5))
                        .foregroundStyle((vaultHealthReport?.issueCount ?? 0) > 0 ? .orange : .secondary)
                    if let issues = vaultHealthReport?.issueCount, issues > 0 {
                        Text("\(issues)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(language.localized(
                en: "Vault Link Health",
                zh: "工作区链接健康检查",
                ja: "ボールトのリンク健全性チェック"
            ))
            .accessibilityLabel(language.localized(
                en: "Vault Link Health",
                zh: "工作区链接健康检查",
                ja: "ボールトのリンク健全性チェック"
            ))
            .accessibilityIdentifier("pks-inspector-graph-health")

            Button {
                showLocateSearch.toggle()
                if !showLocateSearch { locateQuery = "" }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(showLocateSearch ? theme.brandAccent : .secondary)
            }
            .buttonStyle(.plain)
            .help(language.localized(
                en: "Locate document in workspace",
                zh: "搜索定位工作区文档",
                ja: "ワークスペース内のドキュメントを検索"
            ))
            .accessibilityLabel(language.localized(
                en: "Locate document in workspace",
                zh: "搜索定位工作区文档",
                ja: "ワークスペース内のドキュメントを検索"
            ))
            .accessibilityIdentifier("pks-inspector-graph-locate")

            Text(language.localized(
                en: "\(neighborCount) linked",
                zh: "\(neighborCount) 个关联",
                ja: "\(neighborCount) 件のリンク"
            ))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private var locateSearchBar: some View {
        let trimmedLocate = locateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                TextField(
                    language.localized(
                        en: "Locate workspace note…",
                        zh: "定位工作区文档…",
                        ja: "ワークスペースのノートを検索…"
                    ),
                    text: $locateQuery
                )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .accessibilityIdentifier("pks-inspector-graph-locate-input")

                if !locateQuery.isEmpty {
                    Button {
                        locateQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.localized(
                        en: "Clear search",
                        zh: "清除搜索",
                        ja: "検索をクリア"
                    ))
                    .accessibilityIdentifier("pks-inspector-graph-locate-clear")
                }
            }

            if !trimmedLocate.isEmpty && locateHits.isEmpty {
                Text(language.localized(
                    en: "No matching workspace documents",
                    zh: "未找到匹配的工作区文档",
                    ja: "一致するワークスペースドキュメントがありません"
                ))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("pks-inspector-graph-locate-empty")
            } else if !locateHits.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(locateHits) { hit in
                        Button {
                            focusedRelativePath = hit.relativePath
                            expandedPaths.removeAll()
                            showLocateSearch = false
                            locateQuery = ""
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: iconName(for: hit.kind))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                Text(hit.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(hit.relativePath)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .background(theme.canvas.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    private func graphCard(_ graph: LeafspanDocumentLinkGraph) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let positionByPath = Dictionary(
                graph.nodes.map { node in
                    (node.relativePath, Self.canvasPoint(for: node.normalizedPosition, in: size))
                },
                uniquingKeysWith: { existing, _ in existing }
            )

            ZStack {
                Canvas { context, _ in
                    for edge in graph.edges {
                        guard let fromPt = positionByPath[edge.fromRelativePath],
                              let toPt = positionByPath[edge.toRelativePath] else { continue }
                        var path = Path()
                        path.move(to: fromPt)
                        path.addLine(to: toPt)
                        let highlighted = hoveredNodeID == edge.fromRelativePath || hoveredNodeID == edge.toRelativePath
                        let strokeColor = edgeColor(for: edge.direction, highlighted: highlighted)
                        context.stroke(
                            path,
                            with: .color(strokeColor),
                            lineWidth: highlighted ? 1.85 : 1.15
                        )
                    }
                }
                .allowsHitTesting(false)

                ForEach(graph.nodes) { node in
                    if let pt = positionByPath[node.relativePath] {
                        nodeButton(node, graph: graph)
                            .position(pt)
                    }
                }
            }
        }
        .frame(height: 205)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.025),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("pks-inspector-local-graph")
    }

    private func nodeButton(_ node: LeafspanDocumentLinkNode, graph: LeafspanDocumentLinkGraph) -> some View {
        let isHovered = hoveredNodeID == node.relativePath
        let diameter: CGFloat = node.isCenter ? 11 : (isHovered ? 10 : 8)
        return Button {
            openNode(node, in: graph)
        } label: {
            VStack(spacing: 2) {
                Circle()
                    .fill(nodeColor(for: node))
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        Circle()
                            .strokeBorder(theme.canvas, lineWidth: node.isCenter ? 2 : 1.5)
                    }
                HStack(spacing: 2) {
                    Text(node.title)
                        .font(.system(size: node.isCenter ? 10 : 9.5, weight: (node.isCenter || isHovered) ? .semibold : .regular))
                        .foregroundStyle((node.isCenter || isHovered) ? .primary : .secondary)
                        .lineLimit(1)
                    if node.canExpand {
                        Text("+")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.brandAccent)
                    }
                }
                .frame(maxWidth: node.isCenter ? 100 : 82)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    theme.canvas.opacity((node.isCenter || isHovered) ? 0.96 : 0.82),
                    in: Capsule()
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(language.localized(en: "Open Document", zh: "打开文档", ja: "ドキュメントを開く")) {
                openNode(node, in: graph)
            }
            if node.canExpand {
                Button(language.localized(en: "Expand Connections", zh: "展开关联节点", ja: "関連ノードを展開")) {
                    expandedPaths.insert(node.relativePath)
                }
            }
            if !node.isCenter {
                Button(language.localized(en: "Focus as Center", zh: "设为图谱中心", ja: "中心としてフォーカス")) {
                    focusedRelativePath = node.relativePath
                    expandedPaths.removeAll()
                }
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredNodeID = node.relativePath
            } else if hoveredNodeID == node.relativePath {
                hoveredNodeID = nil
            }
        }
        .pointingHandCursor()
        .help(tooltip(for: node))
        .accessibilityLabel(node.title)
        .accessibilityIdentifier("pks-graph-node-\(node.title)")
    }

    private func openNode(_ node: LeafspanDocumentLinkNode, in graph: LeafspanDocumentLinkGraph) {
        guard let root else { return }
        if let edge = graph.edges.first(where: {
            ($0.fromRelativePath == graph.centerRelativePath && $0.toRelativePath == node.relativePath)
                || ($0.fromRelativePath == node.relativePath && $0.toRelativePath == graph.centerRelativePath)
        }), let anchor = edge.headingAnchors.first, !anchor.isEmpty {
            onOpenLinkTarget("\(node.relativePath)#\(anchor)")
            return
        }
        let absolutePath = root.standardizedFileURL.appendingPathComponent(node.relativePath).path
        onOpenPath(absolutePath)
    }

    private func legendRow(for graph: LeafspanDocumentLinkGraph) -> some View {
        let directions = Set(graph.nodes.compactMap(\.directionFromCenter))
        return HStack(spacing: 10) {
            if directions.contains(.bidirectional) {
                legendItem(color: theme.brandAccent, label: language.localized(en: "Mutual", zh: "双向", ja: "双方向"))
            }
            if directions.contains(.outgoing) {
                legendItem(color: Color.blue.opacity(0.82), label: language.localized(en: "Out", zh: "出链", ja: "発信"))
            }
            if directions.contains(.incoming) {
                legendItem(color: Color.green.opacity(0.78), label: language.localized(en: "In", zh: "入链", ja: "被リンク"))
            }
            if graph.nodes.contains(where: { $0.hopDistance >= 2 }) {
                legendItem(color: Color.secondary.opacity(0.75), label: language.localized(en: "2-hop", zh: "二级", ja: "2ホップ"))
            }
            Spacer(minLength: 0)
        }
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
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

    private func nodeColor(for node: LeafspanDocumentLinkNode) -> Color {
        if node.isCenter { return theme.brandAccent }
        switch node.directionFromCenter {
        case .bidirectional: return theme.brandAccent
        case .outgoing: return Color.blue.opacity(0.82)
        case .incoming: return Color.green.opacity(0.78)
        case nil: return Color.secondary.opacity(0.75)
        }
    }

    private func edgeColor(for direction: LeafspanDocumentLinkDirection, highlighted: Bool) -> Color {
        let alpha: Double = highlighted ? 0.76 : 0.30
        switch direction {
        case .bidirectional: return theme.brandAccent.opacity(alpha)
        case .outgoing: return Color.blue.opacity(alpha)
        case .incoming: return Color.green.opacity(alpha)
        }
    }

    private func tooltip(for node: LeafspanDocumentLinkNode) -> String {
        let role: String
        if node.isCenter {
            role = language.localized(en: "Current document", zh: "当前文档", ja: "現在のドキュメント")
        } else {
            switch node.directionFromCenter {
            case .bidirectional: role = language.localized(en: "Mutual link", zh: "双向链接", ja: "双方向リンク")
            case .outgoing: role = language.localized(en: "Outgoing link", zh: "出链", ja: "発信リンク")
            case .incoming: role = language.localized(en: "Backlink", zh: "反向链接", ja: "被リンク")
            case nil: role = language.localized(en: "Expanded node", zh: "展开节点", ja: "展開ノード")
            }
        }
        return "\(node.title) · \(role)"
    }
}
