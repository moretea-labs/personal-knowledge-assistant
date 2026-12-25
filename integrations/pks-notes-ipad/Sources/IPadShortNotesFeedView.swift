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

    @State private var isSelectingForMerge = false
    @State private var mergeSelection: Set<URL> = []
    @State private var showsLegacyMigrationBanner = false

    private static let dateFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            if isSelectingForMerge {
                mergeActionBar
                    .padding(.horizontal, isCompact ? 16 : 24)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if showsLegacyMigrationBanner {
                        legacyMigrationBanner
                    }

                    if workspace.shortNotes.isEmpty {
                        emptyStateView
                    } else {
                        ForEach(workspace.shortNotes) { note in
                            shortNoteCard(note)
                        }
                    }
                }
                .padding(.horizontal, isCompact ? 16 : 24)
                .padding(.top, 14)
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
            guard isSelectingForMerge else { return }
            let validURLs = Set(notes.compactMap { documentForNote($0)?.url.standardizedFileURL })
            mergeSelection.formIntersection(validURLs)
            if validURLs.count < 2 {
                isSelectingForMerge = false
                mergeSelection.removeAll()
            }
        }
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
                guard let root = workspace.root else { return }
                Task {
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
            .disabled(mergeSelection.count < 2)
            .accessibilityIdentifier("leafspan.shortNotes.mergeConfirm")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(appearance.theme.accent.opacity(0.3), lineWidth: 0.75))
    }

    private func shortNoteCard(_ note: LeafspanShortNote) -> some View {
        let doc = documentForNote(note)
        let isSelectedForBatch = isBatchSelecting && (doc.map { selectedDocumentIDs.contains($0.id) } ?? false)
        let isSelectedForMerge = !isBatchSelecting && (doc.map { mergeSelection.contains($0.url.standardizedFileURL) } ?? false)
        let showSelectionIndicator = isBatchSelecting || isSelectingForMerge
        let isSelected = isBatchSelecting ? isSelectedForBatch : isSelectedForMerge
        return Button {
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
        } label: {
            VStack(alignment: .leading, spacing: 8) {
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
                            ForEach(note.tags.prefix(3), id: \.self) { tag in
                                Text("#\(tag)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(appearance.theme.secondaryInk)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(appearance.theme.canvas))
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(appearance.theme.surface))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder((isSelected || note.isPinned) ? appearance.theme.accent.opacity(isSelected ? 0.65 : 0.35) : appearance.theme.hairline, lineWidth: isSelected ? 1.25 : 0.75)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.shortNotes.card.\(doc?.url.lastPathComponent ?? note.id)")
        .contextMenu {
            if let doc {
                shortNoteContextMenu(note: note, doc: doc)
            }
        }
    }

    @ViewBuilder
    private func shortNoteContextMenu(note: LeafspanShortNote, doc: LeafspanDocument) -> some View {
        Button {
            let url = doc.url
            Task {
                do {
                    let pinned = try await IPadShortNoteService.togglePinSerialized(at: url)
                    workspace.refreshShortNotes()
                    onShowToast(pinned ? String(localized: "Pinned to Widget") : String(localized: "Unpinned"))
                } catch {
                    workspace.errorMessage = error.localizedDescription
                }
            }
        } label: {
            Label(
                note.isPinned ? String(localized: "Unpin") : String(localized: "Pin to Widget"),
                systemImage: note.isPinned ? "pin.slash" : "pin"
            )
        }

        Button {
            Task {
                guard let promotedDoc = await workspace.promoteShortNote(doc, selectImmediately: false) else {
                    return
                }
                mergeSelection.remove(doc.url.standardizedFileURL)
                onShowToast(String(localized: "Promoted to Long Note"))
                onOpenDocument(promotedDoc)
            }
        } label: {
            Label(String(localized: "Promote to Long Note"), systemImage: "arrow.up.doc")
        }

        if IPadLibraryFeedControlsPolicy.allowsMergeSelectionContextMenu(isBatchSelecting: isBatchSelecting) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isSelectingForMerge = true
                    toggleMergeSelection(doc.url)
                }
            } label: {
                Label(String(localized: "Select to Merge"), systemImage: "doc.on.doc")
            }
        }

        Divider()

        Button(role: .destructive) {
            if workspace.deleteDocument(doc) {
                mergeSelection.remove(doc.url.standardizedFileURL)
                onShowToast(String(localized: "Deleted Short Note"))
            }
        } label: {
            Label(String(localized: "Delete"), systemImage: "trash")
        }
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
        guard orderedURLs.count >= 2 else { return }
        let title = String(localized: "Short Notes Synthesis")
        Task {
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
