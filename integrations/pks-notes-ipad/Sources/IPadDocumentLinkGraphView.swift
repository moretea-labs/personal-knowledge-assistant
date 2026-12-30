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
        let ext = centerURL.pathExtension.lowercased()
        guard (ext == "md" || ext == "markdown"),
              let centerRelativePath = IPadLocalGraphPopover.relativePath(of: centerURL, in: rootURL) else {
            return existingIndex
        }
        var updated = existingIndex
        let existing = updated.document(at: centerRelativePath)
        let fallbackTitle = URL(fileURLWithPath: centerRelativePath)
            .deletingPathExtension()
            .lastPathComponent
        let parsed = LeafspanWorkspaceIndexParser.parseMarkdown(
            centerMarkdown,
            fallbackTitle: fallbackTitle
        )
        let liveDoc = LeafspanIndexedDocument(
            relativePath: centerRelativePath,
            title: parsed.title,
            kind: .markdown,
            fingerprint: LeafspanDocumentFingerprint(
                fileSize: Int64(centerMarkdown.utf8.count),
                modifiedAt: existing?.fingerprint.modifiedAt ?? 0
            ),
            headings: parsed.headings,
            outgoingLinks: parsed.outgoingLinks,
            searchableText: parsed.searchableText
        )
        updated.upsert(liveDoc)
        return updated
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

    @State private var workspaceIndex: LeafspanWorkspaceIndex?
    @State private var expandedPaths: Set<String> = []
    @State private var focusedRelativePath: String?
    @State private var locateQuery = ""
    @State private var brokenLinkCreationError: String?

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
                                graphCanvas(graph)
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
                                brokenLinksSection(graph.brokenLinks)
                            }

                            if !graph.ambiguousLinks.isEmpty {
                                ambiguousLinksSection(graph.ambiguousLinks)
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
        }
        .adaptivePopoverFrame(width: 380, height: 480)
        .onChange(of: centerURL) { _, newURL in
            focusedRelativePath = nil
            expandedPaths.removeAll()
            brokenLinkCreationError = nil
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

    private func brokenLinksSection(_ broken: [LeafspanResolvedLink]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(String(format: String(localized: "Broken Links (%d)"), broken.count), systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 14)
            ForEach(broken.prefix(5)) { item in
                let sourceURL = activeCenterURL
                if let workspaceRoot,
                   LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                       for: item.link.rawTarget,
                       relativeTo: sourceURL,
                       workspaceRoot: workspaceRoot
                   ) != nil {
                    Button {
                        do {
                            if let created = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
                                rawTarget: item.link.rawTarget,
                                sourceURL: sourceURL,
                                workspaceRoot: workspaceRoot,
                                appLock: appLock
                            ) {
                                onSelectPath(created.path)
                            }
                        } catch {
                            brokenLinkCreationError = error.localizedDescription
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.plus")
                                .font(.caption)
                                .foregroundStyle(accentColor)
                            Text(item.link.rawTarget)
                                .font(.caption.monospaced())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(String(localized: "Create"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accentColor)
                        }
                        .padding(.horizontal, 14)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(String(localized: "Create")): \(item.link.rawTarget)")
                    .accessibilityIdentifier("leafspan.localGraph.createBroken.\(item.link.rawTarget)")
                } else {
                    Text(item.link.rawTarget)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .lineLimit(1)
                }
            }
            if broken.count > 5 {
                Text("+\(broken.count - 5)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("leafspan.localGraph.brokenOverflow")
            }
        }
        .padding(.top, 4)
    }

    private func ambiguousLinksSection(_ ambiguous: [LeafspanResolvedLink]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                String(format: String(localized: "Ambiguous Links (%d)"), ambiguous.count),
                systemImage: "arrow.triangle.branch"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 14)

            Text(String(localized: "Multiple notes match this link. Open a candidate or use a folder path."))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)

            ForEach(ambiguous.prefix(5)) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.link.rawTarget)
                        .font(.caption.monospaced().weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)

                    ForEach(item.ambiguousCandidates, id: \.self) { candidate in
                        if let workspaceRoot, let candidateURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: candidate, in: workspaceRoot) {
                            Button {
                                onSelectPath(candidateURL.path)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                        .font(.caption)
                                        .foregroundStyle(accentColor)
                                    Text(candidate)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Text(String(localized: "Open"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(accentColor)
                                }
                                .padding(.horizontal, 14)
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                                    alignment: .leading
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(String(localized: "Open")): \(candidate)")
                            .accessibilityIdentifier("leafspan.localGraph.ambiguous.\(item.link.rawTarget).\(candidate)")
                        }
                    }
                }
            }

            if ambiguous.count > 5 {
                Text("+\(ambiguous.count - 5)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("leafspan.localGraph.ambiguousOverflow")
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.localGraph.ambiguousSection")
    }

    private func graphCanvas(_ graph: LeafspanDocumentLinkGraph) -> some View {
        GeometryReader { geo in
            let size = geo.size
            if size.width > 1, size.height > 1 {
                let positionByPath = Dictionary(
                    graph.nodes.map { node in
                        (node.relativePath, IPadLocalGraphCanvasLayout.point(for: node.normalizedPosition, in: size))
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
                            context.stroke(path, with: .color(edgeColor(for: edge.direction).opacity(0.38)), lineWidth: 1.35)
                        }
                    }
                    .allowsHitTesting(false)

                    ForEach(graph.nodes) { node in
                        if let pt = positionByPath[node.relativePath] {
                            Button {
                                if node.isCenter { return }
                                openNode(node)
                            } label: {
                                VStack(spacing: 2) {
                                    ZStack {
                                        if node.canExpand {
                                            Circle()
                                                .strokeBorder(nodeColor(for: node).opacity(0.45), lineWidth: 1)
                                                .frame(width: 15, height: 15)
                                        }
                                        Circle()
                                            .fill(nodeColor(for: node))
                                            .frame(width: node.isCenter ? 11 : 9, height: node.isCenter ? 11 : 9)
                                    }
                                    Text(node.title)
                                        .font(node.isCenter ? .caption2.weight(.semibold) : .caption2)
                                        .foregroundStyle(node.isCenter ? .primary : .secondary)
                                        .lineLimit(1)
                                        .frame(maxWidth: node.isCenter ? 96 : 76)
                                }
                                .frame(
                                    minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                                    minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(nodeAccessibilityLabel(for: node))
                            .accessibilityAddTraits(node.isCenter ? .isSelected : [])
                            .accessibilityRemoveTraits(node.isCenter ? [] : .isSelected)
                            .position(pt)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.ipad.localGraph")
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

    private func edgeColor(for direction: LeafspanDocumentLinkDirection) -> Color {
        switch direction {
        case .bidirectional: return accentColor
        case .outgoing: return .blue
        case .incoming: return .green
        }
    }

    private func nodeAccessibilityLabel(for node: LeafspanDocumentLinkNode) -> String {
        Self.accessibilityLabel(for: node)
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
