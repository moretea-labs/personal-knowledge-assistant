import LeafspanShared
import SwiftUI

/// Coordinates out-of-band disk link repairs on iPadOS so dirty companion
/// panes flush before rewriting, writes serialize through
/// `IPadMarkdownSaveCoordinator`, memory/search caches invalidate, and any open
/// editors/split panes reload immediately via `.leafspanDocumentDidRestore`.
@MainActor
enum IPadLinkRepairCoordinator {
    static func rewriteLinkInFile(
        sourceURL: URL,
        targetURL: URL,
        workspaceRoot: URL,
        rawTarget: String,
        targetRelativePath: String,
        index: LeafspanWorkspaceIndex?,
        preferFolderQualified: Bool,
        currentWorkspaceRoot: @escaping @MainActor () -> URL?,
        isAppLocked: @escaping @MainActor () -> Bool,
        isNoteProtected: @escaping @MainActor (URL) -> Bool,
        flushPendingEdits: @MainActor (URL) async -> Void = { url in
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(forURL: url, kind: .markdown)
        },
        serializedMutate: @MainActor (
            URL,
            @escaping @MainActor () -> Bool,
            @escaping @Sendable (URL) throws -> LeafspanLinkRewriteResult?
        ) async throws -> LeafspanLinkRewriteResult? = { url, shouldExecute, operation in
            try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
                at: url,
                shouldExecute: shouldExecute,
                operation: operation
            )
        },
        postDidRestore: @MainActor (URL) -> Void = { url in
            NotificationCenter.default.post(name: .leafspanDocumentDidRestore, object: url)
        }
    ) async throws -> LeafspanLinkRewriteResult? {
        let stdSource = sourceURL.standardizedFileURL
        let stdTarget = targetURL.standardizedFileURL
        let expectedRoot = workspaceRoot.standardizedFileURL
        let isAllowed: @MainActor () -> Bool = {
            !Task.isCancelled
                && LeafspanWorkspacePathUtilities.isSamePath(currentWorkspaceRoot(), expectedRoot)
                && !isAppLocked()
                && !isNoteProtected(stdSource)
                && !isNoteProtected(stdTarget)
        }
        guard isAllowed() else { return nil }

        await flushPendingEdits(stdSource)
        guard isAllowed() else { return nil }

        let rewritten: LeafspanLinkRewriteResult?
        do {
            rewritten = try await serializedMutate(stdSource, isAllowed) { fileURL in
                try LeafspanDocumentLinkRepair.rewriteLinkInFile(
                    at: fileURL,
                    workspaceRoot: expectedRoot,
                    matchingRawTarget: rawTarget,
                    toRelativePath: targetRelativePath,
                    index: index,
                    preferFolderQualified: preferFolderQualified
                )
            }
        } catch is CancellationError {
            return nil
        }

        if rewritten != nil, isAllowed() {
            postDidRestore(stdSource)
        }
        return rewritten
    }
}

struct IPadLocalGraphCanvasView: View {
    let graph: LeafspanDocumentLinkGraph
    let accentColor: Color
    let onOpenNode: (LeafspanDocumentLinkNode) -> Void

    var body: some View {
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
                            nodeView(for: node)
                                .position(pt)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.ipad.localGraph")
    }

    private func nodeView(for node: LeafspanDocumentLinkNode) -> some View {
        Button {
            if node.isCenter { return }
            onOpenNode(node)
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
        .accessibilityLabel(IPadLocalGraphPopover.accessibilityLabel(for: node))
        .accessibilityAddTraits(node.isCenter ? .isSelected : [])
        .accessibilityRemoveTraits(node.isCenter ? [] : .isSelected)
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
}

struct IPadLocalGraphBrokenLinksSection: View {
    @EnvironmentObject private var appLock: IPadAppLockController

    let broken: [LeafspanResolvedLink]
    let activeCenterURL: URL
    let workspaceRoot: URL?
    let workspaceIndex: LeafspanWorkspaceIndex?
    let protectedRelativePaths: Set<String>
    let accentColor: Color
    @Binding var showAllBrokenLinks: Bool
    @Binding var relinkBrokenItem: LeafspanResolvedLink?
    @Binding var relinkQuery: String
    let onSelectPath: (String) -> Void
    var onNoteCreated: (() -> Void)? = nil
    let onError: (String) -> Void
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) async -> String?

    var body: some View {
        let visible = showAllBrokenLinks ? broken : Array(broken.prefix(5))
        VStack(alignment: .leading, spacing: 4) {
            Label(String(format: String(localized: "Broken Links (%d)"), broken.count), systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 14)

            ForEach(visible) { item in
                brokenRow(for: item)
            }

            if let relinkItem = relinkBrokenItem, let workspaceIndex {
                IPadLocalGraphRelinkPicker(
                    item: relinkItem,
                    index: workspaceIndex,
                    protectedRelativePaths: protectedRelativePaths,
                    accentColor: accentColor,
                    relinkQuery: $relinkQuery,
                    onDismiss: { relinkBrokenItem = nil },
                    onSelectTarget: { doc in
                        if let error = await onRewriteLink(
                            relinkItem.sourceRelativePath,
                            relinkItem.link.rawTarget,
                            doc.relativePath,
                            false
                        ) {
                            onError(error)
                        } else {
                            relinkBrokenItem = nil
                        }
                    }
                )
                .padding(.horizontal, 14)
            }

            if broken.count > 5 {
                Button(showAllBrokenLinks
                    ? String(localized: "Show fewer")
                    : String(format: String(localized: "Show all (%d)"), broken.count)
                ) {
                    showAllBrokenLinks.toggle()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 14)
                .accessibilityIdentifier("leafspan.localGraph.brokenOverflow")
            }
        }
        .padding(.top, 4)
        .onChange(of: broken) { _, newBroken in
            relinkBrokenItem = LeafspanDocumentLinkRepair.reconciledRelinkTarget(relinkBrokenItem, in: newBroken)
        }
    }

    private func brokenRow(for item: LeafspanResolvedLink) -> some View {
        let canCreate: Bool = {
            guard let workspaceRoot else { return false }
            return LeafspanBrokenLinkNoteCreator.proposedNoteURL(
                for: item.link.rawTarget,
                relativeTo: activeCenterURL,
                workspaceRoot: workspaceRoot
            ) != nil
        }()
        let canRelink = LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(
            sourceRelativePath: item.sourceRelativePath
        )
        return HStack(spacing: 8) {
            Text(item.link.rawTarget)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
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
                    Text(String(localized: "Relink"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(relinkBrokenItem?.id == item.id ? .orange : accentColor)
                        .padding(.horizontal, 6)
                        .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.localGraph.relinkBroken.\(item.link.rawTarget)")
            }

            if canCreate, let workspaceRoot {
                Button {
                    do {
                        if let created = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
                            rawTarget: item.link.rawTarget,
                            sourceURL: activeCenterURL,
                            workspaceRoot: workspaceRoot,
                            appLock: appLock
                        ) {
                            onNoteCreated?()
                            onSelectPath(created.path)
                        }
                    } catch {
                        onError(error.localizedDescription)
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "doc.badge.plus")
                            .font(.caption2)
                        Text(String(localized: "Create"))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(String(localized: "Create")): \(item.link.rawTarget)")
                .accessibilityIdentifier("leafspan.localGraph.createBroken.\(item.link.rawTarget)")
            }
        }
        .padding(.horizontal, 14)
        .frame(
            maxWidth: .infinity,
            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
            alignment: .leading
        )
    }
}

struct IPadLocalGraphRelinkPicker: View {
    let item: LeafspanResolvedLink
    let index: LeafspanWorkspaceIndex
    let protectedRelativePaths: Set<String>
    let accentColor: Color
    @Binding var relinkQuery: String
    let onDismiss: () -> Void
    let onSelectTarget: (LeafspanIndexedDocument) async -> Void
    @State private var isRepairing = false

    private var candidateDocuments: [LeafspanIndexedDocument] {
        LeafspanDocumentLinkRepair.relinkCandidates(
            in: index,
            query: relinkQuery,
            limit: 6,
            excludingRelativePaths: protectedRelativePaths
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField(String(localized: "Search existing notes…"), text: $relinkQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .autocorrectionDisabled()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(
                            minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                            minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Cancel"))
                .accessibilityIdentifier("leafspan.localGraph.relinkCancel")
            }
            if candidateDocuments.isEmpty {
                Text(String(localized: "No matching notes found."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(candidateDocuments, id: \.relativePath) { doc in
                    Button {
                        guard !isRepairing else { return }
                        isRepairing = true
                        Task { @MainActor in
                            defer { isRepairing = false }
                            await onSelectTarget(doc)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: doc.kind == .leafnote ? "scribble.variable" : "doc.text")
                                .font(.caption2)
                                .foregroundStyle(accentColor)
                            Text(doc.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(doc.relativePath)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                        .contentShape(Rectangle())
                    }
                    .disabled(isRepairing)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct IPadLocalGraphAmbiguousLinksSection: View {
    let ambiguous: [LeafspanResolvedLink]
    let workspaceRoot: URL?
    let accentColor: Color
    @Binding var showAllAmbiguousLinks: Bool
    let onSelectPath: (String) -> Void
    let onError: (String) -> Void
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) async -> String?
    @State private var isRepairing = false

    var body: some View {
        let visible = showAllAmbiguousLinks ? ambiguous : Array(ambiguous.prefix(5))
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

            ForEach(visible) { item in
                ambiguousItemView(item)
            }

            if ambiguous.count > 5 {
                Button(showAllAmbiguousLinks
                    ? String(localized: "Show fewer")
                    : String(format: String(localized: "Show all (%d)"), ambiguous.count)
                ) {
                    showAllAmbiguousLinks.toggle()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 14)
                .accessibilityIdentifier("leafspan.localGraph.ambiguousOverflow")
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("leafspan.localGraph.ambiguousSection")
    }

    private func ambiguousItemView(_ item: LeafspanResolvedLink) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.link.rawTarget)
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 14)

            ForEach(item.ambiguousCandidates, id: \.self) { candidate in
                if let workspaceRoot,
                   let candidateURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: candidate, in: workspaceRoot) {
                    HStack(spacing: 8) {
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
                            }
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

                        if LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: item.sourceRelativePath) {
                            Button {
                                guard !isRepairing else { return }
                                isRepairing = true
                                Task { @MainActor in
                                    defer { isRepairing = false }
                                    if let error = await onRewriteLink(
                                        item.sourceRelativePath,
                                        item.link.rawTarget,
                                        candidate,
                                        true
                                    ) {
                                        onError(error)
                                    }
                                }
                            } label: {
                                Text(String(localized: "Use"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 8)
                                    .frame(
                                        minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                            .disabled(isRepairing)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.localGraph.disambiguate.\(candidate)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(
                        maxWidth: .infinity,
                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                        alignment: .leading
                    )
                }
            }
        }
    }
}
