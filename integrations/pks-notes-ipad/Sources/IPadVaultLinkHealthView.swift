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

    struct TriageState: Equatable {
        var selectedTab: Tab = .broken
        var relinkTarget: LeafspanResolvedLink?
        var relinkQuery = ""
        var feedbackMessage: String?
        var errorMessage: String?

        mutating func selectTab(_ tab: Tab) {
            selectedTab = tab
            relinkTarget = nil
            relinkQuery = ""
            feedbackMessage = nil
        }

        mutating func toggleRelink(for item: LeafspanResolvedLink) {
            if relinkTarget?.id == item.id {
                relinkTarget = nil
                relinkQuery = ""
            } else {
                relinkTarget = item
                relinkQuery = LeafspanDocumentLinkRepair.suggestedRelinkQuery(for: item.link)
                feedbackMessage = nil
            }
        }

        mutating func reconcileBrokenLinks(_ brokenLinks: [LeafspanResolvedLink]) {
            relinkTarget = LeafspanDocumentLinkRepair.reconciledRelinkTarget(relinkTarget, in: brokenLinks)
            if relinkTarget == nil {
                relinkQuery = ""
            }
        }

        mutating func recordCreatedMissingNote(
            for item: LeafspanResolvedLink,
            error: String?,
            successMessage: String
        ) {
            if let error {
                errorMessage = error
                feedbackMessage = nil
            } else {
                if relinkTarget?.id == item.id {
                    relinkTarget = nil
                    relinkQuery = ""
                }
                feedbackMessage = successMessage
            }
        }

        mutating func recordRewriteOutcome(
            error: String?,
            successMessage: String,
            clearRelinkTarget: Bool
        ) {
            if let error {
                errorMessage = error
                feedbackMessage = nil
            } else {
                if clearRelinkTarget {
                    relinkTarget = nil
                    relinkQuery = ""
                }
                feedbackMessage = successMessage
            }
        }
    }

    @State private var triage = TriageState()
    @State private var filterQuery = ""
    @State private var isRepairing = false

    private var isFilterActive: Bool {
        !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var filteredBroken: [LeafspanResolvedLink] {
        Self.filterBrokenLinks(report.brokenLinks, query: filterQuery)
    }

    private var filteredAmbiguous: [LeafspanResolvedLink] {
        Self.filterAmbiguousLinks(report.ambiguousLinks, query: filterQuery)
    }

    private var filteredOrphans: [LeafspanIndexedDocument] {
        Self.filterOrphans(report.orphanDocuments, query: filterQuery)
    }

    nonisolated static func filterBrokenLinks(
        _ items: [LeafspanResolvedLink],
        query: String
    ) -> [LeafspanResolvedLink] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.sourceRelativePath.lowercased().contains(q)
                || $0.link.rawTarget.lowercased().contains(q)
        }
    }

    nonisolated static func filterAmbiguousLinks(
        _ items: [LeafspanResolvedLink],
        query: String
    ) -> [LeafspanResolvedLink] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.sourceRelativePath.lowercased().contains(q)
                || $0.link.rawTarget.lowercased().contains(q)
                || $0.ambiguousCandidates.contains(where: { $0.lowercased().contains(q) })
        }
    }

    nonisolated static func filterOrphans(
        _ items: [LeafspanIndexedDocument],
        query: String
    ) -> [LeafspanIndexedDocument] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(q)
                || $0.relativePath.lowercased().contains(q)
        }
    }

    nonisolated static func emptyStateTitle(for tab: Tab, isFiltered: Bool) -> String {
        switch (tab, isFiltered) {
        case (.broken, false):
            return String(localized: "No broken links")
        case (.broken, true):
            return String(localized: "No matching broken links")
        case (.ambiguous, false):
            return String(localized: "No ambiguous links")
        case (.ambiguous, true):
            return String(localized: "No matching ambiguous links")
        case (.orphans, false):
            return String(localized: "No orphan notes")
        case (.orphans, true):
            return String(localized: "No matching orphan notes")
        }
    }

    private var relinkCandidates: [LeafspanIndexedDocument] {
        LeafspanDocumentLinkRepair.relinkCandidates(
            in: workspaceIndex,
            query: triage.relinkQuery,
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

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(String(localized: "Filter by note or target…"), text: $filterQuery)
                    .font(.caption)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("leafspan.linkHealth.filter")
                if !filterQuery.isEmpty {
                    Button {
                        filterQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(
                                minWidth: IPadLocalGraphCanvasLayout.minimumInteractiveTarget,
                                minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Clear filter"))
                    .accessibilityIdentifier("leafspan.linkHealth.filterClear")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            if let feedbackMessage = triage.feedbackMessage {
                feedbackBanner(feedbackMessage)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 4)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        switch triage.selectedTab {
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
                .onChange(of: triage.relinkTarget?.id) { _, newID in
                    guard let newID else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
        .frame(idealWidth: 380, maxWidth: .infinity, idealHeight: 480, maxHeight: .infinity, alignment: .top)
        .adaptivePopoverFrame(width: 380, height: 480)
        .navigationTitle(String(localized: "Vault Link Health"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if report.brokenLinks.isEmpty && !report.ambiguousLinks.isEmpty {
                triage.selectedTab = .ambiguous
            } else if report.brokenLinks.isEmpty && report.ambiguousLinks.isEmpty && !report.orphanDocuments.isEmpty {
                triage.selectedTab = .orphans
            }
        }
        .onChange(of: triage.selectedTab) { _, _ in
            triage.relinkTarget = nil
            triage.relinkQuery = ""
            triage.feedbackMessage = nil
        }
        .onChange(of: report.brokenLinks) { _, newBroken in
            triage.reconcileBrokenLinks(newBroken)
        }
        .alert(
            String(localized: "Action Failed"),
            isPresented: Binding(get: { triage.errorMessage != nil }, set: { if !$0 { triage.errorMessage = nil } })
        ) {
            Button(String(localized: "OK"), role: .cancel) { triage.errorMessage = nil }
        } message: {
            Text(triage.errorMessage ?? "")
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
                triage.feedbackMessage = nil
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
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(targetItem.link.rawTarget)
                        .font(.caption.monospaced().weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(targetItem.sourceRelativePath)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button {
                    triage.relinkTarget = nil
                    triage.relinkQuery = ""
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
            TextField(String(localized: "Search existing notes…"), text: $triage.relinkQuery)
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
                            let err = await onRewriteLink(targetItem.sourceRelativePath, targetItem.link.rawTarget, doc.relativePath, false)
                            triage.recordRewriteOutcome(
                                error: err,
                                successMessage: String(localized: "Relinked link"),
                                clearRelinkTarget: true
                            )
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
                .truncationMode(.middle)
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
        if filteredBroken.isEmpty {
            emptyPlaceholder(Self.emptyStateTitle(for: .broken, isFiltered: isFilterActive), isFiltered: isFilterActive)
        } else {
            ForEach(filteredBroken) { item in
                let canCreate = LeafspanBrokenLinkNoteCreator.canCreateMissingNote(
                    for: item.link.rawTarget,
                    sourceRelativePath: item.sourceRelativePath,
                    workspaceRoot: workspaceRoot
                )
                let canRelink = LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(
                    sourceRelativePath: item.sourceRelativePath
                )
                let isRelinking = canRelink && triage.relinkTarget?.id == item.id
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        sourceInfoHeader(for: item)
                        Spacer(minLength: 4)
                        if canRelink {
                            Button {
                                triage.toggleRelink(for: item)
                            } label: {
                                Text(String(localized: "Relink"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isRelinking ? .orange : accentColor)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 8)
                                    .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(isRelinking ? Color.orange.opacity(0.14) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .disabled(isRepairing)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.linkHealth.relink.\(item.link.rawTarget)")
                        }

                        if canCreate {
                            Button {
                                let err = onCreateMissingNote(item.sourceRelativePath, item.link.rawTarget)
                                triage.recordCreatedMissingNote(
                                    for: item,
                                    error: err,
                                    successMessage: String(localized: "Created missing note")
                                )
                            } label: {
                                Text(String(localized: "Create"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(accentColor)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 6)
                                    .frame(minHeight: IPadLocalGraphCanvasLayout.minimumInteractiveTarget)
                                    .contentShape(Rectangle())
                            }
                            .disabled(isRepairing)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("leafspan.linkHealth.create.\(item.link.rawTarget)")
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if isRelinking {
                        relinkCard(for: item)
                    }
                }
                .id(item.id)
            }
        }
    }

    @ViewBuilder
    private var ambiguousTabContent: some View {
        if filteredAmbiguous.isEmpty {
            emptyPlaceholder(Self.emptyStateTitle(for: .ambiguous, isFiltered: isFilterActive), isFiltered: isFilterActive)
        } else {
            ForEach(filteredAmbiguous) { item in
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
                            if LeafspanDocumentLinkRepair.supportsInPlaceLinkRewrite(sourceRelativePath: item.sourceRelativePath) {
                                Button {
                                    guard !isRepairing else { return }
                                    isRepairing = true
                                    Task { @MainActor in
                                        defer { isRepairing = false }
                                        let err = await onRewriteLink(item.sourceRelativePath, item.link.rawTarget, candidate, true)
                                        triage.recordRewriteOutcome(
                                            error: err,
                                            successMessage: String(localized: "Updated link target"),
                                            clearRelinkTarget: false
                                        )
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
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private var orphansTabContent: some View {
        if filteredOrphans.isEmpty {
            emptyPlaceholder(Self.emptyStateTitle(for: .orphans, isFiltered: isFilterActive), isFiltered: isFilterActive)
        } else {
            ForEach(filteredOrphans, id: \.relativePath) { doc in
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
        let isSelected = triage.selectedTab == tab
        return Button {
            triage.selectTab(tab)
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

    private func emptyPlaceholder(_ text: String, isFiltered: Bool = false) -> some View {
        HStack {
            Spacer()
            Label(text, systemImage: isFiltered ? "magnifyingglass" : "checkmark.seal")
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
