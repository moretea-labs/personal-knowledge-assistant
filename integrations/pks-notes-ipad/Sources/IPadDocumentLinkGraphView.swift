import LeafspanShared
import SwiftUI

enum IPadLocalGraphCanvasLayout {
    static var minimumInteractiveTarget: CGFloat {
        LeafspanDesignMetrics.minimumInteractiveTarget
    }

    static func point(for normalized: CGPoint, in size: CGSize) -> CGPoint {
        LeafspanDocumentLinkGraphLayout.canvasPoint(for: normalized, in: size)
    }
}

enum IPadLocalGraphIndexBuilder {
    static func protectedRelativePaths(
        for protectedPaths: Set<String>,
        workspaceRoot: URL?
    ) -> Set<String> {
        guard let workspaceRoot, !protectedPaths.isEmpty else { return [] }
        let rootURL = workspaceRoot.standardizedFileURL
        var relativePaths: Set<String> = []
        for path in protectedPaths where !path.isEmpty {
            let fileURL = URL(fileURLWithPath: path).standardizedFileURL
            if let rel = IPadLocalGraphPopover.relativePath(of: fileURL, in: rootURL) {
                relativePaths.insert(LeafspanWorkspaceIndex.normalizeRelativePath(rel))
            }
        }
        return relativePaths
    }

    /// Rebuilds the workspace index and overlays the active center note's in-memory
    /// draft so Local Graph reflects unsaved edits immediately without waiting for disk autosave.
    static func buildIndex(
        workspaceRoot: URL,
        centerURL: URL,
        centerMarkdown: String,
        protectedPaths: Set<String> = []
    ) -> LeafspanWorkspaceIndex {
        let rootURL = workspaceRoot.standardizedFileURL
        let rebuilt = LeafspanWorkspaceIndex.rebuild(
            workspaceRoot: rootURL,
            protectedFilePaths: protectedPaths
        )
        return overlayCenterDraft(
            into: rebuilt,
            workspaceRoot: rootURL,
            centerURL: centerURL,
            centerMarkdown: centerMarkdown,
            protectedPaths: protectedPaths
        )
    }

    /// Updates only the active center markdown document inside an existing workspace index,
    /// avoiding a full disk rescan when the user edits the note while Local Graph is open.
    static func overlayCenterDraft(
        into existingIndex: LeafspanWorkspaceIndex,
        workspaceRoot: URL,
        centerURL: URL,
        centerMarkdown: String,
        protectedPaths: Set<String> = []
    ) -> LeafspanWorkspaceIndex {
        let rootURL = workspaceRoot.standardizedFileURL
        guard existingIndex.workspaceRootPath == rootURL.path,
              !IPadLockedNotePrivacyPolicy.isProtectedURL(centerURL, protectedPaths: protectedPaths) else {
            return existingIndex
        }
        return LeafspanDocumentLinkGraphBuilder.overlayingMarkdownDraft(
            into: existingIndex,
            workspaceRoot: rootURL,
            fileURL: centerURL,
            markdown: centerMarkdown
        )
    }

    static func activeSourceURL(centerURL: URL, focusedRelativePath: String?, workspaceRoot: URL?) -> URL {
        guard let workspaceRoot, let focusedRelativePath else { return centerURL }
        return containedDocumentURL(forRelativePath: focusedRelativePath, in: workspaceRoot) ?? centerURL
    }

    static func containedDocumentURL(forRelativePath relativePath: String, in workspaceRoot: URL) -> URL? {
        let canonicalRoot = LeafspanWorkspaceIdentity.canonicalRoot(workspaceRoot)
        let candidate = canonicalRoot.appendingPathComponent(relativePath).standardizedFileURL
        guard case .success = LeafspanPathSecurity.validateContainedURL(candidate, in: canonicalRoot, allowSymlinks: false) else { return nil }
        return candidate
    }

    static func shouldApplyRebuiltIndex(capturedRootURL: URL, currentWorkspaceRoot: URL?) -> Bool {
        guard let currentWorkspaceRoot else { return false }
        return LeafspanWorkspaceIdentity.canonicalRoot(currentWorkspaceRoot) == LeafspanWorkspaceIdentity.canonicalRoot(capturedRootURL)
    }
}

enum IPadLocalGraphDisplayState: Equatable {
    case locateResults
    case loading
    case graph(LeafspanDocumentLinkGraph)
    case empty

    static func resolve(
        locateQuery: String,
        hasWorkspaceRoot: Bool,
        hasWorkspaceIndex: Bool,
        documentGraph: LeafspanDocumentLinkGraph?
    ) -> IPadLocalGraphDisplayState {
        if !locateQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .locateResults
        }
        if hasWorkspaceRoot && !hasWorkspaceIndex {
            return .loading
        }
        if let documentGraph, !documentGraph.isEmpty {
            return .graph(documentGraph)
        }
        return .empty
    }

    /// Avoids rendering a 210pt blank canvas box containing only the center dot
    /// when a note has broken or ambiguous links but zero resolved neighbor documents.
    static func shouldShowCanvas(for graph: LeafspanDocumentLinkGraph) -> Bool {
        graph.nodes.contains(where: { !$0.isCenter })
    }

    static func hasVisibleContent(for graph: LeafspanDocumentLinkGraph) -> Bool {
        shouldShowCanvas(for: graph) || !graph.brokenLinks.isEmpty || !graph.ambiguousLinks.isEmpty
    }
}

/// Cross-document link graph for iPadOS popover & iPhone bottom sheet (`LINK-01` / `IOS-PHONE-04`).
///
/// Powered by `LeafspanWorkspaceIndex` + `LeafspanDocumentLinkGraphBuilder`:
/// - Real cross-document references only (`.outgoing`, `.incoming`, `.bidirectional`; zero fake tag edges)
/// - Multi-hop on-demand node expansion (`expandedPaths`)
/// - Workspace search-to-locate (`locateQuery`)
/// - Explicit broken-link diagnostics without fake graph nodes
/// - Native `.presentationDetents([.medium, .large])` on compact iPhone
struct IPadLocalGraphPopover: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appLock: IPadAppLockController

    let centerURL: URL
    let centerTitle: String
    let markdown: String
    let workspaceRoot: URL?
    let markdownDocuments: [LeafspanDocument]
    let tagIndex: LeafspanTagIndex
    let accentColor: Color
    let onSelectPath: (String) -> Void
    var onOpenSideBySide: ((String) -> Void)? = nil
    var onCommitDraftEdit: ((_ before: String, _ after: String) -> Void)? = nil
    var onWorkspaceMutated: (() -> Void)? = nil

    @State private var workspaceIndex: LeafspanWorkspaceIndex?
    @State private var expandedPaths: Set<String> = []
    @State private var focusedRelativePath: String?
    @State private var locateQuery = ""
    @State private var brokenLinkCreationError: String?
    @State private var showAllBrokenLinks = false
    @State private var showAllAmbiguousLinks = false
    @State private var relinkBrokenItem: LeafspanResolvedLink?
    @State private var relinkQuery = ""
    @State private var showLinkHealth = false

    static func relativePath(of url: URL, in root: URL) -> String? {
        LeafspanDocumentLinkGraphLayout.relativePath(of: url, in: root)
    }

    private var protectedPaths: Set<String> {
        appLock.contentProtectedNotePaths
    }

    private var protectedRelativePaths: Set<String> {
        IPadLocalGraphIndexBuilder.protectedRelativePaths(
            for: protectedPaths,
            workspaceRoot: workspaceRoot
        )
    }

    private var protectedSignature: String {
        protectedPaths.sorted().joined(separator: "\n")
    }

    private var activeCenterRelativePath: String? {
        IPadLocalGraphBrokenLinkPolicy.resolvedCenterRelativePath(
            centerURL: centerURL,
            focusedRelativePath: focusedRelativePath,
            workspaceRoot: workspaceRoot,
            protectedRelativePaths: protectedRelativePaths
        )
    }

    private var activeCenterURL: URL {
        IPadLocalGraphIndexBuilder.activeSourceURL(centerURL: centerURL, focusedRelativePath: activeCenterRelativePath, workspaceRoot: workspaceRoot)
    }

    private var documentGraph: LeafspanDocumentLinkGraph? {
        guard let workspaceIndex,
              let workspaceRoot,
              workspaceIndex.workspaceRootPath == workspaceRoot.standardizedFileURL.path,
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
        guard let workspaceIndex else { return [] }
        let trimmed = locateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return LeafspanDocumentLinkGraphBuilder.locateNodes(
            in: workspaceIndex,
            query: trimmed,
            limit: 8,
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

    private func rewriteLink(
        sourceRelativePath: String,
        rawTarget: String,
        targetRelativePath: String,
        preferFolderQualified: Bool
    ) async -> String? {
        guard let workspaceRoot else { return nil }
        let capturedRoot = workspaceRoot.standardizedFileURL
        let normalizedSource = LeafspanWorkspaceIndex.normalizeRelativePath(sourceRelativePath)
        guard !protectedRelativePaths.contains(normalizedSource),
              !protectedRelativePaths.contains(LeafspanWorkspaceIndex.normalizeRelativePath(targetRelativePath)) else {
            return nil
        }
        let centerRel = Self.relativePath(of: centerURL, in: capturedRoot)
        if let centerRel,
           centerRel == normalizedSource,
           let onCommitDraftEdit {
            guard let rewritten = LeafspanDocumentLinkRepair.retargetLink(
                in: markdown,
                matchingRawTarget: rawTarget,
                toRelativePath: targetRelativePath,
                sourceRelativePath: normalizedSource,
                index: workspaceIndex,
                preferFolderQualified: preferFolderQualified
            ) else {
                return String(localized: "Could not locate that link to repair.")
            }
            onCommitDraftEdit(markdown, rewritten.markdown)
            if let existing = workspaceIndex {
                workspaceIndex = IPadLocalGraphIndexBuilder.overlayCenterDraft(
                    into: existing,
                    workspaceRoot: capturedRoot,
                    centerURL: centerURL,
                    centerMarkdown: rewritten.markdown,
                    protectedPaths: protectedPaths
                )
            }
            return nil
        }

        guard let sourceURL = IPadLocalGraphIndexBuilder.containedDocumentURL(
            forRelativePath: normalizedSource,
            in: capturedRoot
        ),
              let targetURL = IPadLocalGraphIndexBuilder.containedDocumentURL(
                  forRelativePath: targetRelativePath,
                  in: capturedRoot
              ) else {
            return String(localized: "Could not locate that link to repair.")
        }
        let currentIndex = workspaceIndex
        do {
            let rewritten = try await IPadLinkRepairCoordinator.rewriteLinkInFile(
                sourceURL: sourceURL,
                targetURL: targetURL,
                workspaceRoot: capturedRoot,
                rawTarget: rawTarget,
                targetRelativePath: targetRelativePath,
                index: currentIndex,
                preferFolderQualified: preferFolderQualified,
                currentWorkspaceRoot: { self.workspaceRoot },
                isAppLocked: { appLock.isLocked },
                isNoteProtected: { appLock.isNoteContentProtected($0) }
            )
            guard let rewritten else {
                guard let currentRoot = self.workspaceRoot,
                      LeafspanWorkspacePathUtilities.isSamePath(currentRoot, capturedRoot),
                      !appLock.isLocked,
                      !appLock.isNoteContentProtected(sourceURL),
                      !appLock.isNoteContentProtected(targetURL) else {
                    return nil
                }
                return String(localized: "Could not locate that link to repair.")
            }
            if let existing = self.workspaceIndex {
                self.workspaceIndex = existing.overlayingMarkdownDraft(
                    relativePath: normalizedSource,
                    markdown: rewritten.markdown
                )
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var displayState: IPadLocalGraphDisplayState {
        IPadLocalGraphDisplayState.resolve(
            locateQuery: locateQuery,
            hasWorkspaceRoot: workspaceRoot != nil,
            hasWorkspaceIndex: workspaceIndex != nil,
            documentGraph: documentGraph
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                locateSearchBar
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch displayState {
                        case .locateResults:
                            locateResultsSection
                        case .loading:
                            HStack {
                                Spacer()
                                ProgressView()
                                    .accessibilityIdentifier("leafspan.localGraph.loading")
                                Spacer()
                            }
                            .padding(.vertical, 48)
                        case .graph(let graph):
                            if IPadLocalGraphDisplayState.shouldShowCanvas(for: graph) {
                                IPadLocalGraphCanvasView(
                                    graph: graph,
                                    accentColor: accentColor,
                                    onOpenNode: { openNode($0) }
                                )
                                    .frame(maxWidth: .infinity)
                                    .frame(height: horizontalSizeClass == .compact ? 220 : 210)
                                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.75)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .padding(.horizontal, 14)

                                neighborListSection(graph)
                            }

                            if !graph.brokenLinks.isEmpty {
                                IPadLocalGraphBrokenLinksSection(
                                    broken: graph.brokenLinks,
                                    activeCenterURL: activeCenterURL,
                                    workspaceRoot: workspaceRoot,
                                    workspaceIndex: workspaceIndex,
                                    protectedRelativePaths: protectedRelativePaths,
                                    accentColor: accentColor,
                                    showAllBrokenLinks: $showAllBrokenLinks,
                                    relinkBrokenItem: $relinkBrokenItem,
                                    relinkQuery: $relinkQuery,
                                    onSelectPath: onSelectPath,
                                    onNoteCreated: onWorkspaceMutated,
                                    onError: { brokenLinkCreationError = $0 },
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

                            if !graph.ambiguousLinks.isEmpty {
                                IPadLocalGraphAmbiguousLinksSection(
                                    ambiguous: graph.ambiguousLinks,
                                    workspaceRoot: workspaceRoot,
                                    accentColor: accentColor,
                                    showAllAmbiguousLinks: $showAllAmbiguousLinks,
                                    onSelectPath: onSelectPath,
                                    onError: { brokenLinkCreationError = $0 },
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
                        case .empty:
                            ContentUnavailableView {
                                Label(String(localized: "Link Graph"), systemImage: "circle.hexagongrid")
                            } description: {
                                Text(String(localized: "Link to other notes using [[Note]] or Markdown links to see connections here."))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                            .accessibilityIdentifier("leafspan.localGraph.empty")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle(String(localized: "Link Graph"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if workspaceIndex != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showLinkHealth = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: (vaultHealthReport?.issueCount ?? 0) > 0 ? "exclamationmark.shield" : "checkmark.shield")
                                    .foregroundStyle((vaultHealthReport?.issueCount ?? 0) > 0 ? .orange : accentColor)
                                if let issues = vaultHealthReport?.issueCount, issues > 0 {
                                    Text("\(issues)")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                        .accessibilityLabel(String(localized: "Vault Link Health"))
                        .accessibilityIdentifier("leafspan.localGraph.health")
                    }
                }
                if IPadMarkdownCompactModalPolicy.shouldShowDoneButton(isCompact: horizontalSizeClass == .compact) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(String(localized: "Done")) {
                            dismiss()
                        }
                        .accessibilityIdentifier("leafspan.localGraph.done")
                    }
                }
                if !expandedPaths.isEmpty || focusedRelativePath != nil {
                    let placement: ToolbarItemPlacement = IPadMarkdownCompactModalPolicy.localGraphResetPlacement(
                        isCompact: horizontalSizeClass == .compact
                    ) == .topBarLeading ? .topBarLeading : .topBarTrailing
                    ToolbarItem(placement: placement) {
                        Button(String(localized: "Reset")) {
                            expandedPaths.removeAll()
                            focusedRelativePath = nil
                        }
                        .accessibilityIdentifier("leafspan.localGraph.reset")
                    }
                }
            }
            .navigationDestination(isPresented: $showLinkHealth) {
                if let workspaceIndex, let workspaceRoot, let report = vaultHealthReport {
                    IPadVaultLinkHealthView(
                        report: report,
                        workspaceIndex: workspaceIndex,
                        workspaceRoot: workspaceRoot,
                        protectedRelativePaths: protectedRelativePaths,
                        accentColor: accentColor,
                        onSelectPath: { path in
                            onSelectPath(path)
                        },
                        onCreateMissingNote: { sourceRel, rawTarget in
                            guard let sourceURL = IPadLocalGraphIndexBuilder.containedDocumentURL(
                                forRelativePath: sourceRel,
                                in: workspaceRoot
                            ) else { return nil }
                            do {
                                if let created = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
                                    rawTarget: rawTarget,
                                    sourceURL: sourceURL,
                                    workspaceRoot: workspaceRoot,
                                    appLock: appLock
                                ) {
                                    if let createdRel = Self.relativePath(of: created, in: workspaceRoot),
                                       let liveIndex = self.workspaceIndex {
                                        let starter = "# \(created.deletingPathExtension().lastPathComponent)\n\n"
                                        self.workspaceIndex = liveIndex.overlayingMarkdownDraft(
                                            relativePath: createdRel,
                                            markdown: starter
                                        )
                                    }
                                    onWorkspaceMutated?()
                                    onSelectPath(created.path)
                                }
                                return nil
                            } catch {
                                return error.localizedDescription
                            }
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
        .adaptivePopoverFrame(width: 380, height: 480)
        .onChange(of: centerURL) { _, newURL in
            focusedRelativePath = nil
            expandedPaths.removeAll()
            brokenLinkCreationError = nil
            showAllBrokenLinks = false
            showAllAmbiguousLinks = false
            relinkBrokenItem = nil
            relinkQuery = ""
            if let workspaceRoot, let existing = workspaceIndex {
                workspaceIndex = IPadLocalGraphIndexBuilder.overlayCenterDraft(
                    into: existing,
                    workspaceRoot: workspaceRoot,
                    centerURL: newURL,
                    centerMarkdown: markdown,
                    protectedPaths: protectedPaths
                )
            }
        }
        .onChange(of: workspaceRoot?.standardizedFileURL) { _, _ in
            focusedRelativePath = nil
            expandedPaths.removeAll()
            locateQuery = ""
            brokenLinkCreationError = nil
            showAllBrokenLinks = false
            showAllAmbiguousLinks = false
            relinkBrokenItem = nil
            relinkQuery = ""
            workspaceIndex = nil
        }
        .onChange(of: markdown) { _, newMarkdown in
            guard let workspaceRoot, let existing = workspaceIndex else { return }
            workspaceIndex = IPadLocalGraphIndexBuilder.overlayCenterDraft(
                into: existing,
                workspaceRoot: workspaceRoot,
                centerURL: centerURL,
                centerMarkdown: newMarkdown,
                protectedPaths: protectedPaths
            )
        }
        .onChange(of: appLock.isLocked) { _, isLocked in
            if isLocked {
                dismiss()
            }
        }
        .onChange(of: protectedPaths) { _, _ in
            let blocked = protectedRelativePaths
            if let focused = focusedRelativePath,
               blocked.contains(LeafspanWorkspaceIndex.normalizeRelativePath(focused)) {
                focusedRelativePath = nil
            }
            expandedPaths.subtract(blocked)
            if appLock.isNoteContentProtected(centerURL) {
                dismiss()
            }
        }
        .alert(
            String(localized: "Action Failed"),
            isPresented: Binding(
                get: { brokenLinkCreationError != nil },
                set: { if !$0 { brokenLinkCreationError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                brokenLinkCreationError = nil
            }
        } message: {
            Text(brokenLinkCreationError ?? "")
        }
        .task(id: "\(workspaceRoot?.standardizedFileURL.path ?? "")|\(protectedSignature)") {
            guard let workspaceRoot else {
                workspaceIndex = nil
                return
            }
            let rootURL = workspaceRoot.standardizedFileURL
            let targetURL = centerURL
            let liveMarkdown = markdown
            let currentProtected = protectedPaths
            let rebuilt = await Task.detached(priority: .utility) {
                IPadLocalGraphIndexBuilder.buildIndex(
                    workspaceRoot: rootURL,
                    centerURL: targetURL,
                    centerMarkdown: liveMarkdown,
                    protectedPaths: currentProtected
                )
            }.value
            guard !Task.isCancelled, IPadLocalGraphIndexBuilder.shouldApplyRebuiltIndex(capturedRootURL: rootURL, currentWorkspaceRoot: workspaceRoot) else { return }
            workspaceIndex = IPadLocalGraphIndexBuilder.overlayCenterDraft(
                into: rebuilt,
                workspaceRoot: rootURL,
                centerURL: centerURL,
                centerMarkdown: markdown,
                protectedPaths: protectedPaths
            )
        }
    }

    private var locateSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField(String(localized: "Locate workspace document"), text: $locateQuery)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .accessibilityIdentifier("leafspan.localGraph.searchField")
            if !locateQuery.isEmpty {
                Button {
                    locateQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(
                            minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear Search"))
                .accessibilityIdentifier("leafspan.localGraph.searchClear")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, locateQuery.isEmpty ? 12 : 4)
        .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var locateResultsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if locateHits.isEmpty {
                Text(String(localized: "No matching workspace documents"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            } else {
                ForEach(locateHits) { hit in
                    Button {
                        focusedRelativePath = hit.relativePath
                        expandedPaths.removeAll()
                        locateQuery = ""
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: iconName(for: hit.kind))
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(hit.relativePath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "scope")
                                .font(.caption)
                                .foregroundStyle(accentColor)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.localGraph.locateResult.\(hit.relativePath)")
                }
            }
        }
    }

    private func neighborListSection(_ graph: LeafspanDocumentLinkGraph) -> some View {
        let nonCenterNodes = graph.nodes.filter { !$0.isCenter }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(nonCenterNodes) { node in
                HStack(spacing: 10) {
                    Button {
                        openNode(node)
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(nodeColor(for: node))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(node.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    if protectedRelativePaths.contains(LeafspanWorkspaceIndex.normalizeRelativePath(node.relativePath)) {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(accentColor)
                                            .accessibilityLabel(String(localized: "Locked"))
                                    }
                                }
                                Text(relationSubtitle(for: node))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .frame(
                            maxWidth: .infinity,
                            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if horizontalSizeClass != .compact,
                       let onOpenSideBySide,
                       let workspaceRoot,
                       let target = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: node.relativePath, in: workspaceRoot),
                       IPadLockedNotePrivacyPolicy.canOpenCompanion(
                           targetURL: target,
                           isAppLocked: appLock.isLocked,
                           protectedPaths: protectedPaths
                       ) {
                        Button {
                            onOpenSideBySide(target.path)
                        } label: {
                            Image(systemName: "rectangle.split.2x1")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(
                                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Open Side by Side"))
                    }

                    if node.canExpand {
                        Button {
                            expandedPaths.insert(node.relativePath)
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.subheadline)
                                .foregroundStyle(accentColor)
                                .frame(
                                    minWidth: LeafspanDesignMetrics.minimumInteractiveTarget,
                                    minHeight: LeafspanDesignMetrics.minimumInteractiveTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Expand connections"))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
        }
    }

    private func openNode(_ node: LeafspanDocumentLinkNode) {
        guard let workspaceRoot, let fullURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: node.relativePath, in: workspaceRoot) else { return }
        onSelectPath(fullURL.path)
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
        if node.isCenter { return accentColor }
        switch node.directionFromCenter {
        case .bidirectional: return accentColor
        case .outgoing: return .blue
        case .incoming: return .green
        case nil: return .secondary
        }
    }

    static func accessibilityLabel(for node: LeafspanDocumentLinkNode) -> String {
        if node.isCenter {
            return node.title
        }
        return "\(node.title), \(relationSubtitleText(for: node))"
    }

    private func relationSubtitle(for node: LeafspanDocumentLinkNode) -> String {
        Self.relationSubtitleText(for: node)
    }

    private static func relationSubtitleText(for node: LeafspanDocumentLinkNode) -> String {
        switch node.directionFromCenter {
        case .bidirectional: return String(localized: "Mutual Link")
        case .outgoing: return String(localized: "Outgoing Link")
        case .incoming: return String(localized: "Backlink")
        case nil: return String(localized: "2-hop Connection")
        }
    }
}
