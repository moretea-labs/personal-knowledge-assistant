import LeafspanShared
import SwiftUI

enum IPadLibraryFeedControlsPolicy {
    enum ShortNoteTapBehavior: Equatable {
        case toggleBatchSelection
        case toggleMergeSelection
        case openDocument
    }

    static func isShortNotesFeedActive(
        section: IPadLibrarySection,
        selectedTag: String?,
        currentFolder: LeafspanDocument?,
        isSearchActive: Bool
    ) -> Bool {
        !isSearchActive && section == .shortNotes && selectedTag == nil && currentFolder == nil
    }

    static func showsSortAndDisplayModeControls(isShortNotesFeedActive: Bool) -> Bool {
        !isShortNotesFeedActive
    }

    static func showsSelectModeControl(isSearchActive: Bool, displayedItemsCount: Int) -> Bool {
        !isSearchActive && displayedItemsCount > 0
    }

    static func tapBehavior(
        isBatchSelecting: Bool,
        isMergeSelecting: Bool
    ) -> ShortNoteTapBehavior {
        if isBatchSelecting {
            return .toggleBatchSelection
        }
        if isMergeSelecting {
            return .toggleMergeSelection
        }
        return .openDocument
    }

    static func allowsMergeSelectionContextMenu(isBatchSelecting: Bool) -> Bool {
        !isBatchSelecting
    }

    static func shouldClearMergeSelection(isBatchSelecting: Bool) -> Bool {
        isBatchSelecting
    }

    static func shouldPreserveNativeOrder(
        section: IPadLibrarySection,
        selectedTag: String?
    ) -> Bool {
        selectedTag == nil && (section == .recent || section == .shortNotes)
    }

    static func shouldExitSelectionMode(
        isSelecting: Bool,
        displayedItemsCount: Int
    ) -> Bool {
        isSelecting && displayedItemsCount == 0
    }
}

struct IPadShortNotesMutationGate: Equatable {
    private(set) var isMerging = false
    private(set) var isMigratingLegacy = false
    private(set) var inFlightItemURLs: Set<URL> = []

    mutating func beginMerge() -> Bool {
        guard !isMerging else { return false }
        isMerging = true
        return true
    }

    mutating func endMerge() { isMerging = false }

    mutating func beginLegacyMigration() -> Bool {
        guard !isMigratingLegacy else { return false }
        isMigratingLegacy = true
        return true
    }

    mutating func endLegacyMigration() { isMigratingLegacy = false }

    mutating func beginItemMutation(_ url: URL) -> Bool {
        let key = url.standardizedFileURL
        guard !inFlightItemURLs.contains(key) else { return false }
        inFlightItemURLs.insert(key)
        return true
    }

    mutating func endItemMutation(_ url: URL) {
        inFlightItemURLs.remove(url.standardizedFileURL)
    }

    func isItemInFlight(_ url: URL) -> Bool {
        inFlightItemURLs.contains(url.standardizedFileURL)
    }
}

enum IPadShortNotesFeedFilter: Equatable, Hashable {
    case all
    case pinned
    case voice
    case tag(String)
}

enum IPadShortNotesFeedFilterPolicy {
    static func topTags(from notes: [LeafspanShortNote], limit: Int = 8) -> [String] {
        var counts: [String: (display: String, count: Int)] = [:]
        for note in notes {
            var seenInNote: Set<String> = []
            for tag in note.tags {
                let lower = tag.lowercased()
                guard seenInNote.insert(lower).inserted else { continue }
                if var existing = counts[lower] {
                    existing.count += 1
                    counts[lower] = existing
                } else {
                    counts[lower] = (display: tag, count: 1)
                }
            }
        }
        return counts.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.display.localizedCaseInsensitiveCompare(rhs.display) == .orderedAscending
            }
            .prefix(limit)
            .map(\.display)
    }

    static func filter(
        _ notes: [LeafspanShortNote],
        by filter: IPadShortNotesFeedFilter
    ) -> [LeafspanShortNote] {
        switch filter {
        case .all:
            return notes
        case .pinned:
            return notes.filter(\.isPinned)
        case .voice:
            return notes.filter { $0.source?.hasPrefix("voice") == true }
        case .tag(let tag):
            return notes.filter { note in
                note.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
        }
    }

    static func reconciledFilter(
        _ current: IPadShortNotesFeedFilter,
        for notes: [LeafspanShortNote]
    ) -> IPadShortNotesFeedFilter {
        switch current {
        case .all:
            return .all
        case .pinned:
            return notes.contains(where: \.isPinned) ? .pinned : .all
        case .voice:
            return notes.contains(where: { $0.source?.hasPrefix("voice") == true }) ? .voice : .all
        case .tag(let tag):
            let stillExists = notes.contains { note in
                note.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            }
            return stillExists ? .tag(tag) : .all
        }
    }

    static func filterForEnteringMerge(
        current: IPadShortNotesFeedFilter,
        notes: [LeafspanShortNote]
    ) -> IPadShortNotesFeedFilter {
        guard notes.count >= 2 else { return current }
        return filter(notes, by: current).count >= 2 ? current : .all
    }

    static func matchesTag(_ filter: IPadShortNotesFeedFilter, tag: String) -> Bool {
        if case .tag(let activeTag) = filter {
            return activeTag.caseInsensitiveCompare(tag) == .orderedSame
        }
        return false
    }
}

struct IPadShortNotesFeedView: View {
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var appearance: IPadAppearanceStore

    let isCompact: Bool
    var isBatchSelecting: Bool = false
    var selectedDocumentIDs: Set<String> = []
    var onToggleBatchSelection: ((LeafspanDocument) -> Void)? = nil
    let onOpenDocument: (LeafspanDocument) -> Void
    let onQuickCapture: (_ voice: Bool) -> Void
    let onShowToast: (String) -> Void

    @State private var activeFilter: IPadShortNotesFeedFilter = .all
    @State private var isSelectingForMerge = false
    @State private var mergeSelection: Set<URL> = []
    @State private var showsLegacyMigrationBanner = false
    @State private var mutationGate = IPadShortNotesMutationGate()

    private static let dateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private var availableTags: [String] {
        IPadShortNotesFeedFilterPolicy.topTags(from: workspace.shortNotes, limit: 8)
    }

    private var hasPinnedNotes: Bool {
        workspace.shortNotes.contains(where: \.isPinned)
    }

    private var hasVoiceNotes: Bool {
        workspace.shortNotes.contains { $0.source?.hasPrefix("voice") == true }
    }

    private var filteredShortNotes: [LeafspanShortNote] {
        IPadShortNotesFeedFilterPolicy.filter(workspace.shortNotes, by: activeFilter)
    }

    private var showsFilterBar: Bool {
        !isBatchSelecting && !isSelectingForMerge && !workspace.shortNotes.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if isSelectingForMerge {
                mergeActionBar
                    .padding(.horizontal, isCompact ? 16 : 24)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
            } else if showsFilterBar {
                filterAndActionBar
                    .padding(.horizontal, isCompact ? 16 : 24)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if showsLegacyMigrationBanner {
                        legacyMigrationBanner
                    }

                    if workspace.shortNotes.isEmpty {
                        emptyStateView
                    } else if filteredShortNotes.isEmpty {
                        filteredEmptyStateView
                    } else {
                        ForEach(filteredShortNotes) { note in
                            shortNoteCard(note)
                        }
                    }
                }
                .padding(.horizontal, isCompact ? 16 : 24)
                .padding(.top, showsFilterBar ? 8 : 14)
                .padding(.bottom, (isCompact || isBatchSelecting) ? 88 : 24)
            }
        }
        .background(appearance.theme.canvas)
        .onChange(of: isBatchSelecting) { _, selecting in
            if IPadLibraryFeedControlsPolicy.shouldClearMergeSelection(isBatchSelecting: selecting) {
                isSelectingForMerge = false
                mergeSelection.removeAll()
            }
        }
        .task(id: workspace.root) {
            let root = workspace.root
            let hasLegacy = await Task.detached(priority: .utility) {
                IPadShortNoteService.hasLegacyQuickCapture(in: root)
            }.value
            if !Task.isCancelled {
                showsLegacyMigrationBanner = hasLegacy
            }
        }
        .onChange(of: workspace.shortNotes) { _, notes in
            activeFilter = IPadShortNotesFeedFilterPolicy.reconciledFilter(activeFilter, for: notes)
            guard isSelectingForMerge else { return }
            let validURLs = Set(notes.compactMap { documentForNote($0)?.url.standardizedFileURL })
            mergeSelection.formIntersection(validURLs)
            if validURLs.count < 2 {
                isSelectingForMerge = false
                mergeSelection.removeAll()
            }
        }
    }

    private var filterAndActionBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(title: String(localized: "All"), isSelected: activeFilter == .all) {
                        activeFilter = .all
                    }
                    if hasPinnedNotes {
                        filterChip(
                            title: String(localized: "Pinned"),
                            systemImage: "pin.fill",
                            isSelected: activeFilter == .pinned
                        ) {
                            activeFilter = activeFilter == .pinned ? .all : .pinned
                        }
                    }
                    if hasVoiceNotes {
                        filterChip(
                            title: String(localized: "Voice"),
                            systemImage: "waveform",
                            isSelected: activeFilter == .voice
                        ) {
                            activeFilter = activeFilter == .voice ? .all : .voice
                        }
                    }
                    ForEach(availableTags, id: \.self) { tag in
                        let selected = IPadShortNotesFeedFilterPolicy.matchesTag(activeFilter, tag: tag)
                        filterChip(
                            title: "#\(tag)",
                            isSelected: selected
                        ) {
                            activeFilter = selected ? .all : .tag(tag)
                        }
                    }
                }
            }

            if workspace.shortNotes.count >= 2 {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        activeFilter = IPadShortNotesFeedFilterPolicy.filterForEnteringMerge(
                            current: activeFilter,
                            notes: workspace.shortNotes
                        )
                        isSelectingForMerge = true
                        mergeSelection.removeAll()
                    }
                } label: {
                    Label(String(localized: "Merge"), systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule(style: .continuous).fill(appearance.theme.surface))
                        .overlay(Capsule(style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("leafspan.shortNotes.startMerge")
            }
        }
    }

    private func filterChip(
        title: String,
        systemImage: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? Color.white : appearance.theme.secondaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? appearance.theme.accent : appearance.theme.surface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? Color.clear : appearance.theme.hairline, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private var filteredEmptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(appearance.theme.mutedInk)
            Text(String(localized: "No matching short notes"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appearance.theme.ink)
            Button(String(localized: "Clear Filter")) {
                activeFilter = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("leafspan.shortNotes.clearFilter")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    private var legacyMigrationBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(appearance.theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Legacy Quick Capture.md found"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appearance.theme.ink)
                Text(String(localized: "Convert entries into individual Short Notes for widgets and pinning."))
                    .font(.caption)
                    .foregroundStyle(appearance.theme.secondaryInk)
            }
            Spacer(minLength: 8)
            Button(String(localized: "Migrate")) {
                guard let root = workspace.root, mutationGate.beginLegacyMigration() else { return }
                Task {
                    defer { mutationGate.endLegacyMigration() }
                    do {
                        let count = try await Task.detached(priority: .userInitiated) {
                            try IPadShortNoteService.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: root)
                        }.value
                        if count > 0 {
                            showsLegacyMigrationBanner = false
                            workspace.refresh()
                            onShowToast(String(format: String(localized: "Migrated %d short notes"), count))
                        }
                    } catch {
                        workspace.errorMessage = error.localizedDescription
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(mutationGate.isMigratingLegacy)
            .accessibilityIdentifier("leafspan.shortNotes.migrateLegacy")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.hairline, lineWidth: 0.75))
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(appearance.theme.accent)
                .frame(width: 56, height: 56)
                .background(Circle().fill(appearance.theme.selectionFill))

            Text(String(localized: "No Short Notes Yet"))
                .font(.headline)
                .foregroundStyle(appearance.theme.ink)

            Text(String(localized: "Capture fleeting thoughts, quotes, or voice memos in one tap. Pin favorites to your Home Screen widget or promote them to long notes anytime."))
                .font(.subheadline)
                .foregroundStyle(appearance.theme.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            HStack(spacing: 10) {
                Button {
                    onQuickCapture(false)
                } label: {
                    Label(String(localized: "Quick Note"), systemImage: "square.and.pencil")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("leafspan.shortNotes.emptyQuickNote")

                Button {
                    onQuickCapture(true)
                } label: {
                    Label(String(localized: "Voice Note"), systemImage: "mic.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("leafspan.shortNotes.emptyVoiceNote")
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var mergeActionBar: some View {
        HStack(spacing: 10) {
            Button(String(localized: "Cancel")) {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isSelectingForMerge = false
                    mergeSelection.removeAll()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("leafspan.shortNotes.mergeCancel")

            Text(String(format: String(localized: "%d selected"), mergeSelection.count))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(appearance.theme.secondaryInk)

            Spacer(minLength: 8)

            Button {
                mergeSelectedShortNotes()
            } label: {
                Label(String(localized: "Merge into Long Note"), systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(mergeSelection.count < 2 || mutationGate.isMerging)
            .accessibilityIdentifier("leafspan.shortNotes.mergeConfirm")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.accent.opacity(0.3), lineWidth: 0.75))
    }

    private func handleCardTap(_ doc: LeafspanDocument?) {
        guard let doc else { return }
        switch IPadLibraryFeedControlsPolicy.tapBehavior(
            isBatchSelecting: isBatchSelecting,
            isMergeSelecting: isSelectingForMerge
        ) {
        case .toggleBatchSelection:
            onToggleBatchSelection?(doc)
        case .toggleMergeSelection:
            toggleMergeSelection(doc.url)
        case .openDocument:
            onOpenDocument(doc)
        }
    }

    private func performTogglePin(for doc: LeafspanDocument) {
        let url = doc.url
        guard mutationGate.beginItemMutation(url) else { return }
        Task {
            defer { mutationGate.endItemMutation(url) }
            do {
                let pinned = try await IPadShortNoteService.togglePinSerialized(at: url)
                workspace.refreshShortNotes()
                onShowToast(pinned ? String(localized: "Pinned to Widget") : String(localized: "Unpinned"))
            } catch {
                workspace.errorMessage = error.localizedDescription
            }
        }
    }

    private func performPromote(for doc: LeafspanDocument) {
        let url = doc.url
        guard mutationGate.beginItemMutation(url) else { return }
        Task {
            defer { mutationGate.endItemMutation(url) }
            guard let promotedDoc = await workspace.promoteShortNote(doc, selectImmediately: false) else {
                return
            }
            mergeSelection.remove(url.standardizedFileURL)
            onShowToast(String(localized: "Promoted to Long Note"))
            onOpenDocument(promotedDoc)
        }
    }

    private func shortNoteCard(_ note: LeafspanShortNote) -> some View {
        let doc = documentForNote(note)
        let isSelectedForBatch = isBatchSelecting && (doc.map { selectedDocumentIDs.contains($0.id) } ?? false)
        let isSelectedForMerge = !isBatchSelecting && (doc.map { mergeSelection.contains($0.url.standardizedFileURL) } ?? false)
        let showSelectionIndicator = isBatchSelecting || isSelectingForMerge
        let isSelected = isBatchSelecting ? isSelectedForBatch : isSelectedForMerge
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                handleCardTap(doc)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    if showSelectionIndicator {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18))
                            .foregroundStyle(isSelected ? appearance.theme.accent : appearance.theme.mutedInk)
                            .padding(.top, 1)
                    }
                    Text(note.previewText.isEmpty ? note.title : note.previewText)
                        .font(.body)
                        .foregroundStyle(appearance.theme.ink)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.shortNotes.card.\(doc?.url.lastPathComponent ?? note.id)")

            shortNoteCardFooter(note: note, doc: doc, showSelectionIndicator: showSelectionIndicator)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder((isSelected || note.isPinned) ? appearance.theme.accent.opacity(isSelected ? 0.65 : 0.35) : appearance.theme.hairline, lineWidth: isSelected ? 1.25 : 0.75)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            handleCardTap(doc)
        }
        .contextMenu {
            if let doc {
                shortNoteContextMenu(note: note, doc: doc)
            }
        }
    }

    private func shortNoteCardFooter(
        note: LeafspanShortNote,
        doc: LeafspanDocument?,
        showSelectionIndicator: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if note.isPinned {
                Label(String(localized: "Pinned"), systemImage: "pin.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(appearance.theme.accent)
            }
            if note.source?.hasPrefix("voice") == true {
                Image(systemName: "waveform")
                    .font(.caption2)
                    .foregroundStyle(appearance.theme.mutedInk)
            }
            Text(Self.dateFormatter.localizedString(for: note.createdAt, relativeTo: Date()))
                .font(.caption2)
                .foregroundStyle(appearance.theme.mutedInk)

            Spacer(minLength: 4)

            if !note.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(note.tags.prefix(2), id: \.self) { tag in
                        if showSelectionIndicator {
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(appearance.theme.secondaryInk)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(appearance.theme.canvas))
                        } else {
                            let isTagActive = IPadShortNotesFeedFilterPolicy.matchesTag(activeFilter, tag: tag)
                            Button {
                                activeFilter = isTagActive ? .all : .tag(tag)
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption2.weight(isTagActive ? .semibold : .medium))
                                    .foregroundStyle(isTagActive ? Color.white : appearance.theme.secondaryInk)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(isTagActive ? appearance.theme.accent : appearance.theme.canvas))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !showSelectionIndicator, let doc {
                let isItemBusy = mutationGate.isItemInFlight(doc.url)
                HStack(spacing: 2) {
                    Button {
                        performTogglePin(for: doc)
                    } label: {
                        Image(systemName: note.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(note.isPinned ? appearance.theme.accent : appearance.theme.mutedInk)
                            .frame(minWidth: 32, minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .accessibilityLabel(note.isPinned ? String(localized: "Unpin") : String(localized: "Pin to Widget"))
                    .accessibilityIdentifier("leafspan.shortNotes.pin.\(doc.url.lastPathComponent)")

                    Button {
                        performPromote(for: doc)
                    } label: {
                        Image(systemName: "arrow.up.doc")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(appearance.theme.mutedInk)
                            .frame(minWidth: 32, minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .accessibilityLabel(String(localized: "Promote to Long Note"))
                    .accessibilityIdentifier("leafspan.shortNotes.promote.\(doc.url.lastPathComponent)")
                }
            }
        }
    }

    @ViewBuilder
    private func shortNoteContextMenu(note: LeafspanShortNote, doc: LeafspanDocument) -> some View {
        let isItemBusy = mutationGate.isItemInFlight(doc.url)
        Button {
            performTogglePin(for: doc)
        } label: {
            Label(
                note.isPinned ? String(localized: "Unpin") : String(localized: "Pin to Widget"),
                systemImage: note.isPinned ? "pin.slash" : "pin"
            )
        }
        .disabled(isItemBusy)

        Button {
            performPromote(for: doc)
        } label: {
            Label(String(localized: "Promote to Long Note"), systemImage: "arrow.up.doc")
        }
        .disabled(isItemBusy)

        if IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(isBatchSelecting: isBatchSelecting) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    activeFilter = IPadShortNotesFeedFilterPolicy.filterForEnteringMerge(
                        current: activeFilter,
                        notes: workspace.shortNotes
                    )
                    isSelectingForMerge = true
                    toggleMergeSelection(doc.url)
                }
            } label: {
                Label(String(localized: "Select to Merge"), systemImage: "doc.on.doc")
            }
        }

        Divider()

        Button(role: .destructive) {
            let url = doc.url
            guard mutationGate.beginItemMutation(url) else { return }
            defer { mutationGate.endItemMutation(url) }
            if workspace.deleteDocument(doc) {
                mergeSelection.remove(url.standardizedFileURL)
                onShowToast(String(localized: "Deleted Short Note"))
            }
        } label: {
            Label(String(localized: "Delete"), systemImage: "trash")
        }
        .disabled(isItemBusy)
    }

    private func toggleMergeSelection(_ url: URL) {
        let key = url.standardizedFileURL
        if mergeSelection.contains(key) {
            mergeSelection.remove(key)
        } else {
            mergeSelection.insert(key)
        }
    }

    private func mergeSelectedShortNotes() {
        guard let root = workspace.root, mergeSelection.count >= 2 else { return }
        let orderedURLs = workspace.shortNotes
            .compactMap { documentForNote($0)?.url }
            .filter { mergeSelection.contains($0.standardizedFileURL) }
        guard orderedURLs.count >= 2, mutationGate.beginMerge() else { return }
        let title = String(localized: "Short Notes Synthesis")
        Task {
            defer { mutationGate.endMerge() }
            do {
                let mergedURL = try await IPadShortNoteService.mergeToLongNoteSerialized(
                    urls: orderedURLs,
                    title: title,
                    workspaceRoot: root,
                    removeOriginals: false
                )
                let mergedDoc = LeafspanDocument(url: mergedURL, kind: .markdown, modifiedAt: Date())
                isSelectingForMerge = false
                mergeSelection.removeAll()
                workspace.registerCreatedDocument(at: mergedURL, kind: .markdown, selectImmediately: false)
                onShowToast(String(localized: "Merged into Long Note"))
                onOpenDocument(workspace.document(at: mergedURL) ?? mergedDoc)
            } catch {
                workspace.errorMessage = error.localizedDescription
            }
        }
    }

    private func documentForNote(_ note: LeafspanShortNote) -> LeafspanDocument? {
        guard let root = workspace.root else { return nil }
        let targetURL = root.appendingPathComponent(note.relativePath)
        return workspace.document(at: targetURL)
            ?? workspace.shortNoteDocuments.first { $0.url.lastPathComponent == targetURL.lastPathComponent }
    }
}
