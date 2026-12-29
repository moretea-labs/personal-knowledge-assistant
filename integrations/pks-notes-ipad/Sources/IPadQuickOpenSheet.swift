import LeafspanShared
import SwiftUI

enum IPadQuickOpenFollowUp: Equatable {
    case openSplit(LeafspanDocument)
}

enum IPadQuickOpenFollowUpPolicy {
    struct RequestPlan: Equatable {
        let shouldDismissSheet: Bool
        let pendingFollowUp: IPadQuickOpenFollowUp?
        let immediateFollowUp: IPadQuickOpenFollowUp?
    }

    static func planRequest(
        _ followUp: IPadQuickOpenFollowUp,
        isCompact: Bool
    ) -> RequestPlan {
        if isCompact {
            return RequestPlan(
                shouldDismissSheet: true,
                pendingFollowUp: followUp,
                immediateFollowUp: nil
            )
        }
        return RequestPlan(
            shouldDismissSheet: true,
            pendingFollowUp: nil,
            immediateFollowUp: followUp
        )
    }

    static func consumePending(_ pending: inout IPadQuickOpenFollowUp?) -> IPadQuickOpenFollowUp? {
        defer { pending = nil }
        return pending
    }
}

enum IPadQuickOpenSplitPolicy {
    static var minimumTargetSize: CGFloat {
        LeafspanDesignMetrics.minimumInteractiveTarget
    }

    static func canOpenInSplitView(
        selectedPrimary: LeafspanDocument?,
        candidate: LeafspanDocument?,
        isAppLocked: Bool = false,
        protectedPaths: Set<String> = []
    ) -> Bool {
        guard let selectedPrimary, let candidate else { return false }
        guard selectedPrimary.id != candidate.id else { return false }
        return IPadLockedNotePrivacyPolicy.canOpenCompanion(
            targetURL: candidate.url,
            isAppLocked: isAppLocked,
            protectedPaths: protectedPaths
        )
    }

    static func matchedPDFPage(for hit: LeafspanSearchHit, resolvedKind: LeafspanDocumentKind) -> Int? {
        LeafspanPDFSearchNavigator.matchedPage(
            for: hit,
            isPDF: resolvedKind == .pdf,
            isHandwritten: resolvedKind == .handwritten
        )
    }
}

enum IPadQuickOpenTypeFilter: String, CaseIterable, Identifiable, Equatable {
    case all
    case notes
    case pdfs
    case mindMaps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .notes: String(localized: "Notes")
        case .pdfs: String(localized: "PDFs")
        case .mindMaps: String(localized: "Mind Maps")
        }
    }

    func includes(hit: LeafspanSearchHit, resolvedKind: LeafspanDocumentKind?) -> Bool {
        let fallbackExt: String = {
            if let ext = hit.localFileURL?.pathExtension, !ext.isEmpty { return ext.lowercased() }
            if let url = URL(string: hit.uri), !url.pathExtension.isEmpty { return url.pathExtension.lowercased() }
            return URL(fileURLWithPath: hit.uri).pathExtension.lowercased()
        }()
        switch self {
        case .all:
            return true
        case .notes:
            if let resolvedKind {
                return resolvedKind == .markdown || resolvedKind == .handwritten
            }
            return ["md", "markdown", "leafnote"].contains(fallbackExt)
        case .pdfs:
            if let resolvedKind {
                return resolvedKind == .pdf
            }
            return fallbackExt == "pdf"
        case .mindMaps:
            if let resolvedKind {
                return resolvedKind == .mindMap
            }
            return ["mindnode", "xmind", "opml"].contains(fallbackExt)
        }
    }
}

enum IPadQuickOpenSearchPolicy {
    static func filterHits(
        _ hits: [LeafspanSearchHit],
        by filter: IPadQuickOpenTypeFilter,
        resolveKind: (LeafspanSearchHit) -> LeafspanDocumentKind?
    ) -> [LeafspanSearchHit] {
        guard filter != .all else { return hits }
        return hits.filter { filter.includes(hit: $0, resolvedKind: resolveKind($0)) }
    }
    static func resolvedEntries(
        indexedEntries: [LeafspanSearchEntry],
        fallbackDocuments: [LeafspanDocument]
    ) -> [LeafspanSearchEntry] {
        if !indexedEntries.isEmpty {
            return indexedEntries
        }
        guard !fallbackDocuments.isEmpty else { return [] }
        return LeafspanSearchEntry.entries(from: fallbackDocuments)
    }

    static func shouldOfferCreateNote(for query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !LeafspanTagIndex.isMetadataQuery(trimmed)
    }

    static func shouldApplySearchResult(
        capturedRootURL: URL,
        currentRootURL: URL?,
        capturedQuery: String,
        currentQuery: String
    ) -> Bool {
        guard let currentRootURL else { return false }
        let sameRoot = LeafspanWorkspaceIdentity.canonicalRoot(currentRootURL)
            == LeafspanWorkspaceIdentity.canonicalRoot(capturedRootURL)
        return sameRoot && currentQuery.trimmingCharacters(in: .whitespacesAndNewlines) == capturedQuery
    }

    static func mergeHits(
        metadataHits: [LeafspanSearchHit] = [],
        searchHits: [LeafspanSearchHit],
        instantHits: [LeafspanSearchHit],
        searchedEntryURIs: Set<String>
    ) -> [LeafspanSearchHit] {
        var seenURIs = Set<String>()
        var ordered: [LeafspanSearchHit] = []

        for hit in metadataHits where seenURIs.insert(hit.uri).inserted {
            ordered.append(hit)
        }

        if searchHits.isEmpty {
            for hit in instantHits where seenURIs.insert(hit.uri).inserted {
                ordered.append(hit)
            }
            return ordered
        }

        let searchURIs = Set(searchHits.map(\.uri))
        for hit in instantHits {
            guard !seenURIs.contains(hit.uri),
                  !searchURIs.contains(hit.uri),
                  !searchedEntryURIs.contains(hit.uri) else {
                continue
            }
            seenURIs.insert(hit.uri)
            ordered.append(hit)
        }

        for hit in searchHits where seenURIs.insert(hit.uri).inserted {
            ordered.append(hit)
        }
        return ordered
    }
}

struct IPadQuickOpenSheet: View {
    var onRequestSplitView: ((LeafspanDocument) -> Void)? = nil

    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var foundation: IPadWorkspaceFoundationState
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [LeafspanSearchHit] = []
    @State private var typeFilter: IPadQuickOpenTypeFilter = .all
    @State private var visibleLimit = 20
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var createNoteError: String?
    @FocusState private var isQueryFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredResults: [LeafspanSearchHit] {
        IPadQuickOpenSearchPolicy.filterHits(results, by: typeFilter) { hit in
            (workspace.document(withID: hit.uri)
                ?? hit.localFileURL.flatMap { workspace.document(at: $0) })?.kind
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(appearance.theme.accent)

                    TextField(String(localized: "Jump to note, PDF, or mind map…"), text: $query)
                        .font(.body)
                        .foregroundStyle(appearance.theme.ink)
                        .focused($isQueryFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .submitLabel(.go)
                        .accessibilityIdentifier("leafspan.quickOpen.searchField")
                        .onSubmit {
                            openTopMatch()
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(appearance.theme.mutedInk)
                                .frame(
                                    minWidth: IPadQuickOpenSplitPolicy.minimumTargetSize,
                                    minHeight: IPadQuickOpenSplitPolicy.minimumTargetSize
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Clear Search"))
                        .accessibilityIdentifier("leafspan.quickOpen.clear")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(appearance.theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, trimmedQuery.isEmpty ? 12 : 8)

                if !trimmedQuery.isEmpty {
                    typeFilterBar
                }

                Rectangle()
                    .fill(appearance.theme.hairline)
                    .frame(height: 0.5)

                if trimmedQuery.isEmpty {
                    recentDocumentsList
                } else if isSearching && results.isEmpty {
                    VStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                } else if filteredResults.isEmpty && !results.isEmpty && typeFilter != .all {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(appearance.theme.mutedInk)
                        Text(String(localized: "No Results"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                        Button {
                            typeFilter = .all
                        } label: {
                            Text(String(localized: "All Types"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("leafspan.quickOpen.resetFilter")
                        Spacer()
                    }
                } else if filteredResults.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(appearance.theme.mutedInk)
                        Text(String(localized: "No Results"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appearance.theme.ink)
                        if workspace.root != nil && IPadQuickOpenSearchPolicy.shouldOfferCreateNote(for: trimmedQuery) {
                            Button {
                                if let created = workspace.createNewNote(title: trimmedQuery) {
                                    foundation.updateSession(document: created) { $0.presentationMode = .edit }
                                    dismiss()
                                } else {
                                    createNoteError = workspace.errorMessage ?? String(localized: "Unable to create note.")
                                }
                            } label: {
                                Label(
                                    String(format: String(localized: "Create “%@”"), trimmedQuery),
                                    systemImage: "doc.badge.plus"
                                )
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(Capsule(style: .continuous).fill(appearance.theme.accent))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                } else {
                    searchHitsList
                }
            }
            .background(appearance.theme.canvas)
            .navigationTitle(String(localized: "Quick Open"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Close")) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("leafspan.quickOpen.close")
                }
            }
        }
        .onAppear {
            isQueryFocused = true
        }
        .onChange(of: query) { _, newValue in
            runSearch(newValue)
        }
        .onChange(of: appLock.contentProtectedNotePaths) { _, liveProtected in
            results = IPadLockedNotePrivacyPolicy.sanitizedHits(
                results,
                protectedPaths: liveProtected,
                resolveURL: { hit in
                    (workspace.document(withID: hit.uri) ?? hit.localFileURL.flatMap { workspace.document(at: $0) })?.url
                }
            )
        }
        .onChange(of: workspace.root?.standardizedFileURL) { _, _ in
            searchTask?.cancel()
            results = []
            isSearching = false
            createNoteError = nil
            if !trimmedQuery.isEmpty {
                runSearch(query)
            }
        }
        .alert(
            String(localized: "Action Failed"),
            isPresented: Binding(
                get: { createNoteError != nil },
                set: { if !$0 { createNoteError = nil } }
            )
        ) {
            Button(String(localized: "OK"), role: .cancel) {
                createNoteError = nil
            }
        } message: {
            Text(createNoteError ?? "")
        }
        .onDisappear {
            searchTask?.cancel()
        }
    }

    private var recentDocumentsList: some View {
        let items = workspace.recentDocuments
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if !items.isEmpty {
                    Text(String(localized: "Documents"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.secondaryInk)
                        .padding(.horizontal, 8)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                }
                ForEach(items) { doc in
                    HStack(spacing: 8) {
                        Button {
                            workspace.selectedDocument = doc
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: doc.kind.iPadSymbolName)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(doc.kind.iPadTint(theme: appearance.theme))
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 5) {
                                        Text(doc.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(appearance.theme.ink)
                                            .lineLimit(1)
                                        if appLock.isNoteLocked(doc.url) {
                                            Image(systemName: "lock.fill")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(appearance.theme.accent)
                                                .accessibilityLabel(String(localized: "Locked"))
                                        }
                                    }
                                    Text(doc.url.deletingLastPathComponent().lastPathComponent)
                                        .font(.caption2)
                                        .foregroundStyle(appearance.theme.mutedInk)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if IPadQuickOpenSplitPolicy.canOpenInSplitView(
                            selectedPrimary: workspace.selectedDocument,
                            candidate: doc,
                            isAppLocked: appLock.isLocked,
                            protectedPaths: appLock.contentProtectedNotePaths
                        ) {
                            splitViewButton(for: doc)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(minHeight: LeafspanDesignMetrics.minimumInteractiveTarget)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(workspace.selectedDocument?.id == doc.id ? appearance.theme.selectionFill : Color.clear)
                    )
                    .hoverEffect(.highlight)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)
        }
    }

    private var typeFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(IPadQuickOpenTypeFilter.allCases) { filter in
                    let selected = typeFilter == filter
                    Button {
                        typeFilter = filter
                        visibleLimit = 20
                    } label: {
                        Text(filter.title)
                            .font(.caption.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.white : appearance.theme.secondaryInk)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? appearance.theme.accent : appearance.theme.surface)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityRemoveTraits(selected ? [] : .isSelected)
                    .accessibilityIdentifier("leafspan.quickOpen.filter.\(filter.rawValue)")
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
    }

    private var searchHitsList: some View {
        let currentHits = filteredResults
        let slice = currentHits.prefix(visibleLimit)
        let prefetchIdx = max(0, slice.count - 4)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(slice.enumerated()), id: \.element.id) { idx, hit in
                    let resolvedDoc = workspace.document(withID: hit.uri)
                        ?? hit.localFileURL.flatMap { workspace.document(at: $0) }
                    HStack(spacing: 8) {
                        Button {
                            openSearchHitWithPDFPage(hit)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(highlighted(hit.title))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(appearance.theme.ink)
                                        .lineLimit(1)
                                    if let resolvedDoc, appLock.isNoteLocked(resolvedDoc.url) {
                                        Image(systemName: "lock.fill")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(appearance.theme.accent)
                                            .accessibilityLabel(String(localized: "Locked"))
                                    }
                                }
                                if !hit.sourceLocation.isEmpty {
                                    Text(hit.sourceLocation)
                                        .font(.caption2)
                                        .foregroundStyle(appearance.theme.mutedInk)
                                        .lineLimit(1)
                                }
                                let isProtected = resolvedDoc.map { appLock.isNoteContentProtected($0.url) } ?? false
                                if !isProtected, let snippet = hit.snippet, !snippet.isEmpty {
                                    Text(highlighted(snippet))
                                        .font(.caption)
                                        .foregroundStyle(appearance.theme.secondaryInk)
                                        .lineLimit(2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if let resolvedDoc,
                           IPadQuickOpenSplitPolicy.canOpenInSplitView(
                            selectedPrimary: workspace.selectedDocument,
                            candidate: resolvedDoc,
                            isAppLocked: appLock.isLocked,
                            protectedPaths: appLock.contentProtectedNotePaths
                           ) {
                            let matchedPage = IPadQuickOpenSplitPolicy.matchedPDFPage(
                                for: hit,
                                resolvedKind: resolvedDoc.kind
                            )
                            splitViewButton(for: resolvedDoc, matchedPage: matchedPage)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: LeafspanDesignMetrics.minimumInteractiveTarget, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(appearance.theme.surface.opacity(0.55))
                    )
                    .hoverEffect(.highlight)
                    .onAppear {
                        if idx >= prefetchIdx && visibleLimit < currentHits.count {
                            visibleLimit = min(currentHits.count, visibleLimit + 20)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private func runSearch(_ raw: String) {
        searchTask?.cancel()
        visibleLimit = 20
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let root = workspace.root else {
            results = []
            typeFilter = .all
            isSearching = false
            return
        }

        // Phase 0: Instant #tag or frontmatter `key:value` matches from derived tag index.
        let metadataHits = workspace.metadataSearchHits(for: cleaned)

        // Phase 1: Instant filename hits (<1ms, zero disk I/O, works even before background search index finishes).
        let instantDocs = workspace.flattenedOpenableDocuments
        let instantHits: [LeafspanSearchHit] = instantDocs.compactMap { doc in
            guard doc.name.localizedCaseInsensitiveContains(cleaned)
                    || doc.url.lastPathComponent.localizedCaseInsensitiveContains(cleaned) else {
                return nil
            }
            return LeafspanSearchHit(
                documentId: doc.id,
                chunkId: nil,
                title: doc.name,
                uri: doc.id,
                sourceType: "local",
                snippet: nil,
                score: 1.0,
                headingPath: nil
            )
        }
        let cappedInstantHits = Array(instantHits.prefix(40))
        results = Array(
            IPadQuickOpenSearchPolicy.mergeHits(
                metadataHits: metadataHits,
                searchHits: [],
                instantHits: cappedInstantHits,
                searchedEntryURIs: []
            ).prefix(40)
        )

        let indexedEntries = workspace.searchEntries
        let fallbackDocuments = indexedEntries.isEmpty ? workspace.documents : []
        guard !indexedEntries.isEmpty || !fallbackDocuments.isEmpty else {
            isSearching = false
            return
        }

        let protectedPaths = appLock.contentProtectedNotePaths
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let (mergedHits, searchedURIs) = await Task.detached(priority: .userInitiated) { () -> ([LeafspanSearchHit], Set<String>) in
                let effectiveEntries = IPadQuickOpenSearchPolicy.resolvedEntries(
                    indexedEntries: indexedEntries,
                    fallbackDocuments: fallbackDocuments
                )
                let searchableEntries = IPadLockedNotePrivacyPolicy.filterSearchEntries(
                    effectiveEntries,
                    protectedPaths: protectedPaths
                )
                let hits = searchableEntries.isEmpty
                    ? []
                    : LeafspanPDFSearchNavigator.searchWorkspaceWithPDFs(
                        entries: searchableEntries,
                        root: root,
                        query: cleaned,
                        cache: LeafspanWorkspaceSearchCache.shared
                    ).hits
                return (hits, Set(searchableEntries.map(\.id)))
            }.value
            guard !Task.isCancelled,
                  IPadQuickOpenSearchPolicy.shouldApplySearchResult(
                      capturedRootURL: root,
                      currentRootURL: workspace.root,
                      capturedQuery: cleaned,
                      currentQuery: query
                  ) else { return }
            let liveProtected = appLock.contentProtectedNotePaths
            let rawMerged = IPadQuickOpenSearchPolicy.mergeHits(
                metadataHits: metadataHits,
                searchHits: mergedHits,
                instantHits: cappedInstantHits,
                searchedEntryURIs: searchedURIs
            )
            results = IPadLockedNotePrivacyPolicy.sanitizedHits(
                rawMerged,
                protectedPaths: liveProtected,
                resolveURL: { hit in
                    (workspace.document(withID: hit.uri) ?? hit.localFileURL.flatMap { workspace.document(at: $0) })?.url
                }
            )
            isSearching = false
        }
    }

    private func splitViewButton(for doc: LeafspanDocument, matchedPage: Int? = nil) -> some View {
        Button {
            if let matchedPage {
                foundation.updateSession(document: doc) { session in
                    session.viewport.page = matchedPage
                }
            }
            if let onRequestSplitView {
                onRequestSplitView(doc)
            } else {
                guard IPadLockedNotePrivacyPolicy.canOpenCompanion(
                    targetURL: doc.url,
                    isAppLocked: appLock.isLocked,
                    protectedPaths: appLock.contentProtectedNotePaths
                ) else { return }
                foundation.activateCompanion(doc)
                dismiss()
            }
        } label: {
            Image(systemName: "rectangle.split.2x1")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appearance.theme.secondaryInk)
                .frame(
                    width: IPadQuickOpenSplitPolicy.minimumTargetSize,
                    height: IPadQuickOpenSplitPolicy.minimumTargetSize
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Open in Split View"))
        .accessibilityIdentifier("leafspan.quickOpen.split.\(doc.url.lastPathComponent)")
    }

    private func openSearchHitWithPDFPage(_ hit: LeafspanSearchHit) {
        if let resolvedDoc = workspace.document(withID: hit.uri)
            ?? hit.localFileURL.flatMap({ workspace.document(at: $0) }),
           let page = IPadQuickOpenSplitPolicy.matchedPDFPage(for: hit, resolvedKind: resolvedDoc.kind) {
            foundation.updateSession(document: resolvedDoc) { session in
                session.viewport.page = page
            }
        }
        workspace.openSearchHit(hit)
    }

    private func openTopMatch() {
        if let first = filteredResults.first {
            openSearchHitWithPDFPage(first)
            dismiss()
        } else if trimmedQuery.isEmpty, let first = workspace.recentDocuments.first {
            workspace.selectedDocument = first
            dismiss()
        }
    }

    private func highlighted(_ source: String) -> AttributedString {
        let pieces = LeafspanMatchHighlighter.pieces(in: source, query: trimmedQuery)
        var out = AttributedString()
        for piece in pieces {
            var part = AttributedString(piece.text)
            if piece.matched {
                part.backgroundColor = appearance.theme.accent.opacity(0.22)
                part.foregroundColor = appearance.theme.ink
            }
            out.append(part)
        }
        return out
    }
}
