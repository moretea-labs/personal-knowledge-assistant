import LeafspanShared
import SwiftUI

typealias SidebarShortNotesMutationGate = LeafspanShortNotesMutationGate

typealias SidebarShortNotesFilter = LeafspanShortNotesFilter

/// Self-contained macOS sidebar stream for Short Notes:
/// instant inline capture, tag filtering, pin/promote, and multi-note merge into a long Markdown note.
struct SidebarShortNotesView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    let root: URL?
    let selectedURL: URL?
    var workspaceRevision: UInt64 = 0
    let theme: NotesTheme
    let onOpenFile: (URL) -> Void
    let onPrefetchFile: (URL) -> Void
    var onTogglePin: ((URL) async throws -> Bool)? = nil
    var onPromoteToLongNote: ((URL) async throws -> URL)? = nil
    var onDeleteShortNote: ((URL) async -> Bool)? = nil
    var onPrepareReadShortNotes: (([URL]) async throws -> Void)? = nil
    let onWorkspaceMutated: () -> Void
    let onShowMessage: (String) -> Void

    @State private var entries: [LeafspanShortNoteStore.Entry] = []
    @State private var isLoading = false
    @State private var composerText = ""
    @State private var activeFilter: SidebarShortNotesFilter = .all
    @State private var mergeSelection: Set<URL> = []
    @State private var isSelectingForMerge = false
    @State private var reloadNonce = 0
    @State private var showsLegacyMigrationBanner = false
    @State private var evictedShortNotesCount = 0
    @State private var mutationGate = SidebarShortNotesMutationGate()

    private static let relativeDateFormatterChinese: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = Locale(identifier: "zh_Hans")
        return f
    }()

    private static let relativeDateFormatterEnglish: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    private func formattedRelativeDate(_ date: Date) -> String {
        let formatter = isChinese ? Self.relativeDateFormatterChinese : Self.relativeDateFormatterEnglish
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private var isChinese: Bool {
        language.resolved == .simplifiedChinese
    }

    private var allTags: [String] {
        LeafspanFrontmatterTagEditor.normalizedTags(entries.flatMap { $0.note.tags })
    }

    private var hasPinnedEntries: Bool {
        entries.contains { $0.note.isPinned }
    }

    private var hasVoiceEntries: Bool {
        entries.contains { $0.note.source?.hasPrefix("voice") == true }
    }

    private var showsFilterBar: Bool {
        !entries.isEmpty && (hasPinnedEntries || hasVoiceEntries || !allTags.isEmpty)
    }

    private var filteredEntries: [LeafspanShortNoteStore.Entry] {
        SidebarShortNotesFilter.filter(entries, by: activeFilter)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            inlineComposer

            if showsLegacyMigrationBanner {
                legacyMigrationBanner
            }

            if evictedShortNotesCount > 0 {
                evictedCloudBanner
            }

            if isSelectingForMerge {
                mergeActionBar
            }

            if showsFilterBar && !isSelectingForMerge {
                tagFilterRow
            }

            if isLoading && entries.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(isChinese ? "正在读取短笔记…" : "Loading short notes…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            } else if filteredEntries.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(filteredEntries) { entry in
                        shortNoteRow(entry)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
        .padding(.vertical, 6)
        .task(id: SidebarShortNotesSyncPolicy.reloadTaskKey(root: root, workspaceRevision: workspaceRevision, reloadNonce: reloadNonce)) {
            await loadShortNotes()
        }
        .onReceive(NotificationCenter.default.publisher(for: .leafspanMacMarkdownDidSave)) { notification in
            guard let savedURL = notification.object as? URL,
                  let activeRoot = root else { return }
            let knownURLs = Set(entries.map { $0.url.standardizedFileURL })
            Task {
                let shouldReload = await Task.detached(priority: .utility) {
                    SidebarShortNotesSyncPolicy.shouldReloadForSavedMarkdown(
                        url: savedURL,
                        workspaceRoot: activeRoot,
                        knownShortNoteURLs: knownURLs
                    )
                }.value
                guard !Task.isCancelled,
                      shouldReload,
                      root?.standardizedFileURL == activeRoot.standardizedFileURL else { return }
                reloadNonce &+= 1
            }
        }
    }

    private var inlineComposer: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $composerText)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 54, maxHeight: 110)
                .padding(6)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(alignment: .topLeading) {
                    if composerText.isEmpty {
                        Text(isChinese ? "随手记一条短笔记… 支持 #标签" : "Capture a short note… #tag supported")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }

            HStack(spacing: 6) {
                Button {
                    guard SidebarShortNotesFilter.canEnterMerge(itemCount: entries.count) else { return }
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if !isSelectingForMerge {
                            activeFilter = SidebarShortNotesFilter.filterForEnteringMerge(
                                current: activeFilter,
                                entries: entries
                            )
                        }
                        isSelectingForMerge.toggle()
                        if !isSelectingForMerge { mergeSelection.removeAll() }
                    }
                } label: {
                    Image(systemName: isSelectingForMerge ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(
                            isSelectingForMerge
                                ? theme.brandAccent
                                : (SidebarShortNotesFilter.canEnterMerge(itemCount: entries.count) ? Color.secondary : Color.secondary.opacity(0.45))
                        )
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .disabled(!isSelectingForMerge && !SidebarShortNotesFilter.canEnterMerge(itemCount: entries.count))
                .help(isChinese ? "多选短笔记合并为长文档" : "Select multiple short notes to merge into a long note")
                .accessibilityLabel(isChinese ? "多选短笔记合并为长文档" : "Select multiple short notes to merge")
                .accessibilityAddTraits(isSelectingForMerge ? .isSelected : [])
                .accessibilityRemoveTraits(isSelectingForMerge ? [] : .isSelected)
                .accessibilityIdentifier("leafspan.shortNotes.mergeMode")

                Button {
                    NotificationCenter.default.post(name: NotesMenuEvent.voiceQuickCapture, object: nil)
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.brandAccent)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help(isChinese ? "语音闪记（⌃⌥Space）" : "Voice Quick Capture (⌃⌥Space)")
                .accessibilityLabel(isChinese ? "语音闪记" : "Voice Quick Capture")
                .accessibilityIdentifier("leafspan.shortNotes.voiceCapture")

                Spacer(minLength: 4)

                Button {
                    saveInlineShortNote()
                } label: {
                    Text(isChinese ? "记一笔" : "Capture")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.primary.opacity(0.08)
                                : theme.brandAccent,
                            in: Capsule()
                        )
                        .foregroundStyle(
                            composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.secondary
                                : Color.white
                        )
                }
                .buttonStyle(.plain)
                .disabled(root == nil || mutationGate.isSavingInline || composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityIdentifier("leafspan.shortNotes.capture")
            }
        }
        .padding(.horizontal, 8)
    }

    private var mergeActionBar: some View {
        HStack(spacing: 6) {
            Button(isChinese ? "取消" : "Cancel") {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isSelectingForMerge = false
                    mergeSelection.removeAll()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .accessibilityIdentifier("leafspan.shortNotes.mergeCancel")

            Text(isChinese ? "已选 \(mergeSelection.count) 条" : "\(mergeSelection.count) selected")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button(isChinese ? "合并为长笔记" : "Merge to Note") {
                mergeSelectedShortNotes()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            .disabled(mergeSelection.count < 2 || mutationGate.isMerging)
            .accessibilityIdentifier("leafspan.shortNotes.mergeConfirm")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.brandAccent.opacity(colorScheme == .dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
    }

    private var legacyMigrationBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.brandAccent)
            Text(isChinese ? "发现旧版 Quick Capture.md" : "Legacy Quick Capture.md found")
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(isChinese ? "迁移" : "Migrate") {
                migrateLegacyQuickCapture()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(mutationGate.isMigratingLegacy)
            .accessibilityIdentifier("leafspan.shortNotes.migrateLegacy")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
    }

    private var evictedCloudBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.orange)
            Text(evictedCloudBannerText)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(downloadButtonLabel) {
                downloadEvictedShortNotes()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .accessibilityIdentifier("leafspan.shortNotes.downloadEvicted")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 8)
    }

    private var evictedCloudBannerText: String {
        switch language.resolved {
        case .simplifiedChinese:
            return "有 \(evictedShortNotesCount) 条短笔记仍在 iCloud 中未下载"
        case .japanese:
            return "\(evictedShortNotesCount) 件のショートノートが iCloud に未ダウンロードです"
        case .english, .system:
            return "\(evictedShortNotesCount) short notes in iCloud not downloaded"
        }
    }

    private var downloadButtonLabel: String {
        switch language.resolved {
        case .simplifiedChinese: return "下载"
        case .japanese: return "ダウンロード"
        case .english, .system: return "Download"
        }
    }

    private var tagFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                sidebarFilterChip(
                    title: isChinese ? "全部" : "All",
                    isSelected: activeFilter == .all,
                    accessibilityID: "leafspan.shortNotes.filter.all"
                ) {
                    activeFilter = .all
                }
                if hasPinnedEntries {
                    sidebarFilterChip(
                        title: isChinese ? "置顶" : "Pinned",
                        systemImage: "pin.fill",
                        isSelected: activeFilter == .pinned,
                        accessibilityID: "leafspan.shortNotes.filter.pinned"
                    ) {
                        activeFilter = activeFilter == .pinned ? .all : .pinned
                    }
                }
                if hasVoiceEntries {
                    sidebarFilterChip(
                        title: isChinese ? "语音" : "Voice",
                        systemImage: "waveform",
                        isSelected: activeFilter == .voice,
                        accessibilityID: "leafspan.shortNotes.filter.voice"
                    ) {
                        activeFilter = activeFilter == .voice ? .all : .voice
                    }
                }
                ForEach(allTags.prefix(12), id: \.self) { tag in
                    let active = SidebarShortNotesFilter.matchesTag(activeFilter, tag: tag)
                    sidebarFilterChip(
                        title: "#\(tag)",
                        isSelected: active,
                        accessibilityID: "leafspan.shortNotes.tag.\(tag)"
                    ) {
                        activeFilter = active ? .all : .tag(tag)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private func sidebarFilterChip(
        title: String,
        systemImage: String? = nil,
        isSelected: Bool,
        accessibilityID: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? Color.white : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                isSelected ? theme.brandAccent : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .accessibilityIdentifier(accessibilityID)
    }

    private func handleRowTap(_ entry: LeafspanShortNoteStore.Entry) {
        if isSelectingForMerge {
            toggleMergeSelection(entry.url)
        } else {
            onOpenFile(entry.url)
        }
    }

    private func shortNoteRow(_ entry: LeafspanShortNoteStore.Entry) -> some View {
        let isSelected = selectedURL?.standardizedFileURL == entry.url.standardizedFileURL
        let isChecked = mergeSelection.contains(entry.url.standardizedFileURL)
        return LeafspanHoverContainer { isHovered in
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    handleRowTap(entry)
                } label: {
                    HStack(alignment: .top, spacing: 6) {
                        if isSelectingForMerge {
                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 13))
                                .foregroundStyle(isChecked ? theme.brandAccent : .secondary)
                                .padding(.top, 1)
                        }
                        Text(entry.note.previewText.isEmpty ? entry.note.title : entry.note.previewText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                shortNoteRowFooter(entry, isHovered: isHovered)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected || isChecked
                    ? theme.brandAccent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                    : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04) : Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.02)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        entry.note.isPinned ? theme.brandAccent.opacity(0.32) : Color.primary.opacity(0.06),
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onTapGesture {
                handleRowTap(entry)
            }
            .accessibilityAddTraits(.isButton)
            .onHover { hovering in
                if hovering { onPrefetchFile(entry.url) }
            }
            .contextMenu {
                shortNoteContextMenu(entry)
            }
        }
        .pointingHandCursor()
    }

    private func shortNoteRowFooter(_ entry: LeafspanShortNoteStore.Entry, isHovered: Bool) -> some View {
        HStack(spacing: 6) {
            if entry.note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.brandAccent)
            }
            if entry.note.source?.hasPrefix("voice") == true {
                Image(systemName: "waveform")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Text(formattedRelativeDate(entry.note.createdAt))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 4)
            if isHovered && !isSelectingForMerge {
                let isItemBusy = mutationGate.isItemInFlight(entry.url)
                HStack(spacing: 2) {
                    Button {
                        togglePin(entry)
                    } label: {
                        Image(systemName: entry.note.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(entry.note.isPinned ? theme.brandAccent : .secondary)
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .help(entry.note.isPinned ? (isChinese ? "取消置顶" : "Unpin") : (isChinese ? "置顶" : "Pin"))
                    .accessibilityLabel(entry.note.isPinned ? (isChinese ? "取消置顶" : "Unpin") : (isChinese ? "置顶" : "Pin"))

                    Button {
                        promoteToLongNote(entry)
                    } label: {
                        Image(systemName: "arrow.up.doc")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isItemBusy)
                    .help(isChinese ? "转为长笔记" : "Promote to Long Note")
                    .accessibilityLabel(isChinese ? "转为长笔记" : "Promote to Long Note")
                }
            } else {
                ForEach(entry.note.tags.prefix(2), id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func shortNoteContextMenu(_ entry: LeafspanShortNoteStore.Entry) -> some View {
        let isItemBusy = mutationGate.isItemInFlight(entry.url)
        Button {
            togglePin(entry)
        } label: {
            Label(
                entry.note.isPinned
                    ? (isChinese ? "取消置顶" : "Unpin")
                    : (isChinese ? "置顶" : "Pin"),
                systemImage: entry.note.isPinned ? "pin.slash" : "pin"
            )
        }
        .disabled(isItemBusy)

        Button {
            promoteToLongNote(entry)
        } label: {
            Label(isChinese ? "转为长笔记" : "Promote to Long Note", systemImage: "arrow.up.doc")
        }
        .disabled(isItemBusy)

        if SidebarShortNotesFilter.canEnterMerge(itemCount: entries.count) {
            Button {
                activeFilter = SidebarShortNotesFilter.filterForEnteringMerge(
                    current: activeFilter,
                    entries: entries
                )
                isSelectingForMerge = true
                toggleMergeSelection(entry.url)
            } label: {
                Label(isChinese ? "加入合并" : "Select for Merge", systemImage: "doc.on.doc")
            }
        }

        Divider()

        Button(role: .destructive) {
            deleteShortNote(entry)
        } label: {
            Label(isChinese ? "删除" : "Delete", systemImage: "trash")
        }
        .disabled(isItemBusy)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !entries.isEmpty && activeFilter != .all {
                Text(isChinese ? "没有匹配的短笔记" : "No matching short notes")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Button(isChinese ? "清除筛选" : "Clear Filter") {
                    activeFilter = .all
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityIdentifier("leafspan.shortNotes.clearFilter")
            } else {
                Text(isChinese ? "暂无短笔记" : "No Short Notes Yet")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(isChinese
                     ? "在上方输入框随手记录灵感，或由 iPhone/iPad 小组件与语音速记同步而来。支持随时置顶、转为长笔记或多选合并。"
                     : "Capture fleeting thoughts above or sync from iPhone/iPad widgets and voice capture. Pin, promote, or merge into long notes anytime.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func loadShortNotes() async {
        guard let root else {
            entries = []
            mergeSelection.removeAll()
            isSelectingForMerge = false
            activeFilter = .all
            showsLegacyMigrationBanner = false
            evictedShortNotesCount = 0
            isLoading = false
            return
        }
        isLoading = true
        let result = await Task.detached(priority: .userInitiated) {
            (
                LeafspanShortNoteStore.scanShortNotesReport(in: root),
                LeafspanShortNoteStore.hasLegacyQuickCapture(in: root)
            )
        }.value
        guard !Task.isCancelled else { return }
        entries = result.0.entries
        evictedShortNotesCount = result.0.evictedCount
        let validURLs = Set(entries.map { $0.url.standardizedFileURL })
        mergeSelection.formIntersection(validURLs)
        if isSelectingForMerge && validURLs.count < 2 {
            isSelectingForMerge = false
            mergeSelection.removeAll()
        }
        activeFilter = SidebarShortNotesFilter.reconciled(activeFilter, for: entries)
        showsLegacyMigrationBanner = result.1
        isLoading = false
    }

    private func saveInlineShortNote() {
        let trimmed = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root, !trimmed.isEmpty, mutationGate.beginInlineSave() else { return }
        composerText = ""
        Task {
            defer { mutationGate.endInlineSave() }
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try LeafspanShortNoteStore.createShortNote(
                        body: trimmed,
                        source: "macos",
                        workspaceRoot: root
                    )
                }.value
                reloadNonce &+= 1
                onWorkspaceMutated()
                onShowMessage(isChinese ? "已保存短笔记" : "Saved Short Note")
            } catch {
                if composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    composerText = trimmed
                }
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func togglePin(_ entry: LeafspanShortNoteStore.Entry) {
        let url = entry.url
        guard mutationGate.beginItemMutation(url) else { return }
        Task {
            defer { mutationGate.endItemMutation(url) }
            do {
                let pinned: Bool
                if let onTogglePin {
                    pinned = try await onTogglePin(url)
                } else {
                    pinned = try await Task.detached(priority: .userInitiated) {
                        try LeafspanShortNoteStore.togglePin(at: url)
                    }.value
                }
                reloadNonce &+= 1
                onShowMessage(pinned ? (isChinese ? "已置顶" : "Pinned") : (isChinese ? "已取消置顶" : "Unpinned"))
            } catch {
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func promoteToLongNote(_ entry: LeafspanShortNoteStore.Entry) {
        guard let root else { return }
        let url = entry.url
        guard mutationGate.beginItemMutation(url) else { return }
        Task {
            defer { mutationGate.endItemMutation(url) }
            do {
                let newURL: URL
                let handledByCoordinator = onPromoteToLongNote != nil
                if let onPromoteToLongNote {
                    newURL = try await onPromoteToLongNote(url)
                } else {
                    newURL = try await Task.detached(priority: .userInitiated) {
                        try LeafspanShortNoteStore.promoteToLongNote(
                            at: url,
                            workspaceRoot: root,
                            trashOriginal: { original in
                                _ = try LeafspanCoordinatedFileIO.coordinatedTrash(at: original)
                            }
                        )
                    }.value
                }
                mergeSelection.remove(url.standardizedFileURL)
                reloadNonce &+= 1
                if !handledByCoordinator {
                    onWorkspaceMutated()
                }
                onOpenFile(newURL)
                onShowMessage(isChinese ? "已转为长笔记" : "Promoted to Long Note")
            } catch {
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func mergeSelectedShortNotes() {
        guard let root, mergeSelection.count >= 2 else { return }
        let selectedURLs = entries
            .map(\.url)
            .filter { mergeSelection.contains($0.standardizedFileURL) }
        guard selectedURLs.count >= 2, mutationGate.beginMerge() else { return }
        let defaultTitle = isChinese ? "短笔记汇编" : "Short Notes Synthesis"
        Task {
            defer { mutationGate.endMerge() }
            do {
                if let onPrepareReadShortNotes {
                    try await onPrepareReadShortNotes(selectedURLs)
                }
                let mergedURL = try await Task.detached(priority: .userInitiated) {
                    try LeafspanShortNoteStore.mergeToLongNote(
                        urls: selectedURLs,
                        title: defaultTitle,
                        workspaceRoot: root,
                        removeOriginals: false
                    )
                }.value
                mergeSelection.removeAll()
                isSelectingForMerge = false
                reloadNonce &+= 1
                onWorkspaceMutated()
                onOpenFile(mergedURL)
                onShowMessage(isChinese ? "已合并为长笔记" : "Merged into Long Note")
            } catch {
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func deleteShortNote(_ entry: LeafspanShortNoteStore.Entry) {
        let url = entry.url
        guard mutationGate.beginItemMutation(url) else { return }
        Task {
            defer { mutationGate.endItemMutation(url) }
            if let onDeleteShortNote {
                guard await onDeleteShortNote(url) else { return }
                mergeSelection.remove(url.standardizedFileURL)
                reloadNonce &+= 1
                onShowMessage(isChinese ? "已移至废纸篓" : "Moved to Trash")
                return
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    _ = try LeafspanCoordinatedFileIO.coordinatedTrash(at: url)
                }.value
                mergeSelection.remove(url.standardizedFileURL)
                reloadNonce &+= 1
                onWorkspaceMutated()
                onShowMessage(isChinese ? "已移至废纸篓" : "Moved to Trash")
            } catch {
                onShowMessage(error.localizedDescription)
            }
        }
    }

    static func cloudDownloadFeedbackMessage(
        for result: LeafspanCloudDownloadResult,
        language: AppLanguage
    ) -> String {
        if let firstError = result.failedItems.first?.message {
            return firstError
        }
        if result.requestedCount > 0 {
            switch language.resolved {
            case .simplifiedChinese:
                return "已请求从 iCloud 下载 \(result.requestedCount) 条短笔记。"
            case .japanese:
                return "\(result.requestedCount) 件のショートノートの iCloud ダウンロードをリクエストしました。"
            case .english, .system:
                return "Requested iCloud download for \(result.requestedCount) short notes."
            }
        }
        return language.text("No downloadable iCloud placeholders found.")
    }

    private func downloadEvictedShortNotes() {
        guard let root else { return }
        let folder = root.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: folder)
            }.value
            reloadNonce &+= 1
            onShowMessage(Self.cloudDownloadFeedbackMessage(for: result, language: language))
        }
    }

    private func migrateLegacyQuickCapture() {
        guard let root, mutationGate.beginLegacyMigration() else { return }
        Task {
            defer { mutationGate.endLegacyMigration() }
            do {
                let count = try await Task.detached(priority: .userInitiated) {
                    try LeafspanShortNoteStore.migrateLegacyQuickCaptureIfNeeded(workspaceRoot: root)
                }.value
                if count > 0 {
                    showsLegacyMigrationBanner = false
                    reloadNonce &+= 1
                    onWorkspaceMutated()
                    onShowMessage(isChinese ? "已迁移 \(count) 条短笔记" : "Migrated \(count) short notes")
                }
            } catch {
                onShowMessage(error.localizedDescription)
            }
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
}
