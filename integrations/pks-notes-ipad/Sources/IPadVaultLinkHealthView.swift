import LeafspanShared
import SwiftUI

/// Vault-wide Link Health diagnostics view pushed inside `IPadLocalGraphPopover`'s
/// `NavigationStack` (zero nested-sheet conflicts on iPad/iPhone).
struct IPadVaultLinkHealthView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case broken
        case ambiguous
        case orphans

        var id: String { rawValue }
    }

    let report: LeafspanVaultLinkHealthReport
    let workspaceIndex: LeafspanWorkspaceIndex
    let workspaceRoot: URL
    let protectedRelativePaths: Set<String>
    let accentColor: Color
    let onSelectPath: (String) -> Void
    let onCreateMissingNote: (_ sourceRelativePath: String, _ rawTarget: String) -> String?
    let onRewriteLink: (_ sourceRelativePath: String, _ rawTarget: String, _ targetRelativePath: String, _ preferFolderQualified: Bool) async -> String?

    @State private var selectedTab: Tab = .broken
    @State private var relinkTarget: LeafspanResolvedLink?
    @State private var relinkQuery = ""
    @State private var feedbackMessage: String?
    @State private var errorMessage: String?
    @State private var isRepairing = false

    private var relinkCandidates: [LeafspanIndexedDocument] {
        LeafspanDocumentLinkRepair.relinkCandidates(
            in: workspaceIndex,
            query: relinkQuery,
            limit: 12,
            excludingRelativePaths: protectedRelativePaths
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                tabButton(.broken, title: String(localized: "Broken"), count: report.brokenLinks.count)
                tabButton(.ambiguous, title: String(localized: "Ambiguous"), count: report.ambiguousLinks.count)
                tabButton(.orphans, title: String(localized: "Orphans"), count: report.orphanDocuments.count)
            }
            .padding(3)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("leafspan.linkHealth.picker")

            Divider()

            if feedbackMessage != nil || relinkTarget != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let feedbackMessage {
                        feedbackBanner(feedbackMessage)
                    }
                    if let targetItem = relinkTarget {
                        relinkCard(for: targetItem)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 4)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    switch selectedTab {
                    case .broken:
                        brokenTabContent
                    case .ambiguous:
                        ambiguousTabContent
                    case .orphans:
                        orphansTabContent
                    }
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .adaptivePopoverFrame(width: 380, height: 480)
        .navigationTitle(String(localized: "Vault Link Health"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if report.brokenLinks.isEmpty && !report.ambiguousLinks.isEmpty {
                selectedTab = .ambiguous
            } else if report.brokenLinks.isEmpty && report.ambiguousLinks.isEmpty && !report.orphanDocuments.isEmpty {
                selectedTab = .orphans
            }
        }
        .onChange(of: selectedTab) { _, _ in
            relinkTarget = nil
            feedbackMessage = nil
        }
        .onChange(of: report.brokenLinks) { _, newBroken in
            relinkTarget = LeafspanDocumentLinkRepair.reconciledRelinkTarget(relinkTarget, in: newBroken)
        }
        .alert(
            String(localized: "Action Failed"),
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(String(localized: "OK"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func feedbackBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            Button {
                feedbackMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(
                        minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Dismiss"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func relinkCard(for targetItem: LeafspanResolvedLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(targetItem.link.rawTarget)
                    .font(.caption.monospaced().weight(.semibold))
                Spacer()
                Button {
                    relinkTarget = nil
                } label: {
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
                .accessibilityIdentifier("leafspan.linkHealth.relinkCancel")
            }
            TextField(String(localized: "Search existing notes…"), text: $relinkQuery)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .autocorrectionDisabled()
            if relinkCandidates.count > 3 {
                ScrollView {
                    relinkCandidateList(for: targetItem)
                }
                .frame(height: 148)
            } else {
                relinkCandidateList(for: targetItem)
            }
        }
        .padding(10)
        .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func relinkCandidateList(for targetItem: LeafspanResolvedLink) -> some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            if relinkCandidates.isEmpty {
                Text(String(localized: "No matching notes found."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(relinkCandidates, id: \.relativePath) { doc in
                    Button {
                        guard !isRepairing else { return }
                        isRepairing = true
                        Task { @MainActor in
                            defer { isRepairing = false }
                            if let err = await onRewriteLink(targetItem.sourceRelativePath, targetItem.link.rawTarget, doc.relativePath, false) {
                                errorMessage = err
                                feedbackMessage = nil
                            } else {
                                relinkTarget = nil
                                feedbackMessage = String(localized: "Relinked link")
                            }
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
                            Spacer()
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
    }

    @ViewBuilder
    private func sourceInfoHeader(for item: LeafspanResolvedLink) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(item.link.rawTarget)
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(item.sourceRelativePath)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        if let srcURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: item.sourceRelativePath, in: workspaceRoot) {
            Button {
                onSelectPath(srcURL.path)
            } label: {
                content
                    .frame(
                        maxWidth: .infinity,
                        minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(String(localized: "Open")): \(item.sourceRelativePath)")
        } else {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var brokenTabContent: some View {
        if report.brokenLinks.isEmpty {
            emptyPlaceholder(String(localized: "No broken links"))
        } else {
            ForEach(report.brokenLinks) { item in
                let canCreate = LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                    for: item.link.rawTarget,
                    sourceRelativePath: item.sourceRelativePath,
                    workspaceRoot: workspaceRoot
                )
                HStack(spacing: 8) {
                    sourceInfoHeader(for: item)
                    Spacer(minLength: 4)
                    Button {
                        relinkTarget = item
                        relinkQuery = LeafspanDocumentLinkRepair.suggestedRelinkQuery(for: item.link)
                        feedbackMessage = nil
                    } label: {
                        Text(String(localized: "Relink"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 6)
                            .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("leafspan.linkHealth.relink.\(item.link.rawTarget)")

                    if canCreate {
                        Button {
                            if let err = onCreateMissingNote(item.sourceRelativePath, item.link.rawTarget) {
                                errorMessage = err
                                feedbackMessage = nil
                            } else {
                                if relinkTarget?.id == item.id {
                                    relinkTarget = nil
                                }
                                feedbackMessage = String(localized: "Created missing note")
                            }
                        } label: {
                            Text(String(localized: "Create"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 6)
                                .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.linkHealth.create.\(item.link.rawTarget)")
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var ambiguousTabContent: some View {
        if report.ambiguousLinks.isEmpty {
            emptyPlaceholder(String(localized: "No ambiguous links"))
        } else {
            ForEach(report.ambiguousLinks) { item in
                VStack(alignment: .leading, spacing: 4) {
                    sourceInfoHeader(for: item)
                    ForEach(item.ambiguousCandidates, id: \.self) { candidate in
                        HStack(spacing: 8) {
                            if let candidateURL = IPadLocalGraphIndexBuilder.containedDocumentURL(
                                forRelativePath: candidate,
                                in: workspaceRoot
                            ) {
                                Button {
                                    onSelectPath(candidateURL.path)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.text")
                                            .font(.caption2)
                                            .foregroundStyle(accentColor)
                                        Text(candidate)
                                            .font(.caption2.monospaced())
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
                                .accessibilityIdentifier("leafspan.linkHealth.ambiguous.\(item.link.rawTarget).\(candidate)")
                            } else {
                                Text(candidate)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                            }
                            Button {
                                guard !isRepairing else { return }
                                isRepairing = true
                                Task { @MainActor in
                                    defer { isRepairing = false }
                                    if let err = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, candidate, true) {
                                        errorMessage = err
                                        feedbackMessage = nil
                                    } else {
                                        feedbackMessage = String(localized: "Updated link target")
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
                            .accessibilityIdentifier("leafspan.linkHealth.disambiguate.\(candidate)")
                        }
                    }
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var orphansTabContent: some View {
        if report.orphanDocuments.isEmpty {
            emptyPlaceholder(String(localized: "No orphan notes"))
        } else {
            ForEach(report.orphanDocuments, id: \.relativePath) { doc in
                if let docURL = IPadLocalGraphIndexBuilder.containedDocumentURL(forRelativePath: doc.relativePath, in: workspaceRoot) {
                    Button {
                        onSelectPath(docURL.path)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: doc.kind == .leafnote ? "scribble.variable" : "doc.text")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(doc.relativePath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func tabButton(_ tab: Tab, title: String, count: Int) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            Text("\(title) (\(count))")
                .font(.caption.weight(isSelected ? .semibold : .medium).monospacedDigit())
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color(uiColor: .systemBackground) : Color.clear)
                        .shadow(color: isSelected ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityIdentifier("leafspan.linkHealth.tab.\(tab.rawValue)")
    }

    private func emptyPlaceholder(_ text: String) -> some View {
        HStack {
            Spacer()
            Label(text, systemImage: "checkmark.seal")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 32)
            Spacer()
        }
    }

    @MainActor
    static func createMissingNoteForHealthTriage(
        sourceRelativePath: String,
        rawTarget: String,
        workspaceRoot: URL,
        appLock: IPadAppLockController
    ) -> (createdURL: URL?, errorMessage: String?) {
        guard !appLock.isLocked else {
            return (nil, String(localized: "Unlock protected notes to repair links."))
        }
        guard let sourceURL = IPadLocalGraphIndexBuilder.containedDocumentURL(
            forRelativePath: sourceRelativePath,
            in: workspaceRoot
        ) else {
            return (nil, String(localized: "Could not create missing note."))
        }
        guard !appLock.isNoteContentProtected(sourceURL) else {
            return (nil, String(localized: "Unlock protected notes to repair links."))
        }
        do {
            guard let created = try IPadLocalGraphBrokenLinkPolicy.createMissingNote(
                rawTarget: rawTarget,
                sourceURL: sourceURL,
                workspaceRoot: workspaceRoot,
                appLock: appLock
            ) else {
                return (nil, String(localized: "Could not create missing note."))
            }
            return (created, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }
}
