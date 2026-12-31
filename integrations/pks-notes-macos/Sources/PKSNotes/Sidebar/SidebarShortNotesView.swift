import LeafspanShared
import SwiftUI

typealias SidebarShortNotesMutationGate = LeafspanShortNotesMutationGate

typealias SidebarShortNotesFilter = LeafspanShortNotesFilter

/// Self-contained macOS sidebar stream for Short Notes:
/// instant inline capture, tag filtering, pin/promote, and multi-note merge into a long Markdown note.
struct SidebarShortNotesView: View {
    @Environment(\.notesLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var hotKeyRegistrar = VoiceGlobalHotKeyRegistrar.shared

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
    var currentWorkspaceRoot: (() -> URL?)? = nil
    var protectedFilePaths: Set<String> = []
    let onWorkspaceMutated: () -> Void
    let onShowMessage: (String) -> Void

    @State private var entries: [LeafspanShortNoteStore.Entry] = []
    @State private var isLoading = false
    @State private var composerText = ""
    @State private var activeFilter: SidebarShortNotesFilter = .all
    @State private var mergeSelection: Set<URL> = []
    @State private var isSelectingForMerge = false
    @State private var showingMergeSheet = false
    @State private var mergeTitleInput = ""
    @State private var mergeRemoveOriginals = false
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

    private static let relativeDateFormatterJapanese: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = Locale(identifier: "ja_JP")
        return f
    }()

    private static let relativeDateFormatterEnglish: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    static func formattedRelativeDate(
        _ date: Date,
        language: AppLanguage,
        relativeTo referenceDate: Date = Date()
    ) -> String {
        let formatter: RelativeDateTimeFormatter
        switch language.resolved {
        case .simplifiedChinese:
            formatter = relativeDateFormatterChinese
        case .japanese:
            formatter = relativeDateFormatterJapanese
        case .english, .system:
            formatter = relativeDateFormatterEnglish
        }
        return formatter.localizedString(for: date, relativeTo: referenceDate)
    }

    private func formattedRelativeDate(_ date: Date) -> String {
        Self.formattedRelativeDate(date, language: language)
    }

    private var unprotectedEntries: [LeafspanShortNoteStore.Entry] {
        LeafspanShortNoteStore.unprotectedEntries(entries, protectedFilePaths: protectedFilePaths)
    }

    private var allTags: [String] {
        LeafspanFrontmatterTagEditor.normalizedTags(unprotectedEntries.flatMap { $0.note.tags })
    }

    private var hasPinnedEntries: Bool {
        unprotectedEntries.contains { $0.note.isPinned }
    }

    private var hasVoiceEntries: Bool {
        unprotectedEntries.contains { $0.note.source?.hasPrefix("voice") == true }
    }

    private var showsFilterBar: Bool {
        !unprotectedEntries.isEmpty && (hasPinnedEntries || hasVoiceEntries || !allTags.isEmpty)
    }

    private var filteredEntries: [LeafspanShortNoteStore.Entry] {
        SidebarShortNotesFilter.filter(unprotectedEntries, by: activeFilter)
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

            if isLoading && unprotectedEntries.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(language.localized(en: "Loading short notes…", zh: "正在读取短笔记…", ja: "ショートノートを読み込み中…"))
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
        .sheet(isPresented: $showingMergeSheet) {
            mergeConfirmationSheet
        }
        .onChange(of: protectedFilePaths) { _, newProtected in
            reconcileSelectionAndFilter(protectedPaths: newProtected)
        }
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
                      LeafspanWorkspacePathUtilities.isSamePath(root, activeRoot) else { return }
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
                        Text(language.localized(en: "Capture a short note… #tag supported", zh: "随手记一条短笔记… 支持 #标签", ja: "ショートノートを入力… #タグ対応"))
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
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isSelectingForMerge && !SidebarShortNotesFilter.canEnterMerge(itemCount: entries.count))
                .help(language.localized(en: "Select multiple short notes to merge into a long note", zh: "多选短笔记合并为长文档", ja: "複数のショートノートを選択して長いノートに統合"))
                .accessibilityLabel(language.localized(en: "Select multiple short notes to merge", zh: "多选短笔记合并为长文档", ja: "統合するショートノートを複数選択"))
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
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(
                    VoiceGlobalHotKeyRegistrar.sidebarTooltip(
                        for: hotKeyRegistrar.registrationState,
                        language: language
                    )
                )
                .accessibilityLabel(language.localized(en: "Voice Quick Capture", zh: "语音闪记", ja: "音声クイックキャプチャ"))
                .accessibilityIdentifier("leafspan.shortNotes.voiceCapture")

                Spacer(minLength: 4)

                Button {
                    saveInlineShortNote()
                } label: {
                    Text(language.localized(en: "Capture", zh: "记一笔", ja: "記録"))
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
            Button(language.localized(en: "Cancel", zh: "取消", ja: "キャンセル")) {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isSelectingForMerge = false
                    mergeSelection.removeAll()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .accessibilityIdentifier("leafspan.shortNotes.mergeCancel")

            Text(
                language.localized(
                    en: "\(mergeSelection.count) selected",
                    zh: "已选 \(mergeSelection.count) 条",
                    ja: "\(mergeSelection.count) 件選択中"
                )
            )
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button(language.localized(en: "Merge to Note", zh: "合并为长笔记", ja: "ノートに統合")) {
                presentMergeConfirmation()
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
            Text(language.localized(en: "Legacy Quick Capture.md found", zh: "发现旧版 Quick Capture.md", ja: "旧形式の Quick Capture.md が見つかりました"))
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(language.localized(en: "Migrate", zh: "迁移", ja: "移行")) {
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
                    title: language.localized(en: "All", zh: "全部", ja: "すべて"),
                    isSelected: activeFilter == .all,
                    accessibilityID: "leafspan.shortNotes.filter.all"
                ) {
                    activeFilter = .all
                }
                if hasPinnedEntries {
                    sidebarFilterChip(
                        title: language.localized(en: "Pinned", zh: "置顶", ja: "ピン留め"),
                        systemImage: "pin.fill",
                        isSelected: activeFilter == .pinned,
                        accessibilityID: "leafspan.shortNotes.filter.pinned"
                    ) {
                        activeFilter = activeFilter == .pinned ? .all : .pinned
                    }
                }
                if hasVoiceEntries {
                    sidebarFilterChip(
                        title: language.localized(en: "Voice", zh: "语音", ja: "音声"),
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
        let isItemBusy = mutationGate.isItemInFlight(entry.url)
        return SidebarShortNotesRowView(
            entry: entry,
            isSelected: isSelected,
            isChecked: isChecked,
            isSelectingForMerge: isSelectingForMerge,
            isItemBusy: isItemBusy,
            canEnterMerge: SidebarShortNotesFilter.canEnterMerge(itemCount: entries.count),
            theme: theme,
            language: language,
            colorScheme: colorScheme,
            relativeDateText: formattedRelativeDate(entry.note.createdAt),
            onTap: { handleRowTap(entry) },
            onPrefetch: { onPrefetchFile(entry.url) },
            onTogglePin: { togglePin(entry) },
            onPromoteToLongNote: { promoteToLongNote(entry) },
            onSelectForMerge: {
                activeFilter = SidebarShortNotesFilter.filterForEnteringMerge(
                    current: activeFilter,
                    entries: entries
                )
                isSelectingForMerge = true
                toggleMergeSelection(entry.url)
            },
            onDelete: { deleteShortNote(entry) }
        )
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !entries.isEmpty && activeFilter != .all {
                Text(language.localized(en: "No matching short notes", zh: "没有匹配的短笔记", ja: "一致するショートノートはありません"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Button(language.localized(en: "Clear Filter", zh: "清除筛选", ja: "フィルタを解除")) {
                    activeFilter = .all
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityIdentifier("leafspan.shortNotes.clearFilter")
            } else {
                Text(language.localized(en: "No Short Notes Yet", zh: "暂无短笔记", ja: "ショートノートはまだありません"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(
                    language.localized(
                        en: "Capture fleeting thoughts above or sync from iPhone/iPad widgets and voice capture. Pin, promote, or merge into long notes anytime.",
                        zh: "在上方输入框随手记录灵感，或由 iPhone/iPad 小组件与语音速记同步而来。支持随时置顶、转为长笔记或多选合并。",
                        ja: "上の入力欄に思いつきをすぐ記録したり、iPhone/iPad ウィジェットや音声キャプチャから同期できます。ピン留め、長いノートへの変換、複数ノートの統合に対応しています。"
                    )
                )
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    nonisolated static func shouldApplyWorkspaceResult(capturedRoot: URL, currentRoot: URL?) -> Bool {
        guard let currentRoot else { return false }
        return LeafspanWorkspacePathUtilities.isSamePath(currentRoot, capturedRoot, resolveSymlinks: true)
    }

    private func isCurrentWorkspace(_ capturedRoot: URL) -> Bool {
        let liveRoot = currentWorkspaceRoot?() ?? root
        return Self.shouldApplyWorkspaceResult(capturedRoot: capturedRoot, currentRoot: liveRoot)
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
        guard !Task.isCancelled, isCurrentWorkspace(root) else { return }
        entries = result.0.entries
        evictedShortNotesCount = result.0.evictedCount
        reconcileSelectionAndFilter(protectedPaths: protectedFilePaths)
        showsLegacyMigrationBanner = result.1
        isLoading = false
    }

    private func reconcileSelectionAndFilter(protectedPaths: Set<String>) {
        let safe = LeafspanShortNoteStore.unprotectedEntries(entries, protectedFilePaths: protectedPaths)
        let validURLs = Set(safe.map { $0.url.standardizedFileURL })
        mergeSelection.formIntersection(validURLs)
        if isSelectingForMerge && validURLs.count < 2 {
            isSelectingForMerge = false
            mergeSelection.removeAll()
            showingMergeSheet = false
        }
        activeFilter = SidebarShortNotesFilter.reconciled(activeFilter, for: safe)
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
                guard isCurrentWorkspace(root) else { return }
                reloadNonce &+= 1
                onWorkspaceMutated()
                onShowMessage(language.localized(en: "Saved Short Note", zh: "已保存短笔记", ja: "ショートノートを保存しました"))
            } catch {
                guard isCurrentWorkspace(root) else { return }
                if composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    composerText = trimmed
                }
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func togglePin(_ entry: LeafspanShortNoteStore.Entry) {
        let url = entry.url
        let expectedRoot = root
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
                if let expectedRoot, !isCurrentWorkspace(expectedRoot) { return }
                reloadNonce &+= 1
                onShowMessage(
                    pinned
                        ? language.localized(en: "Pinned", zh: "已置顶", ja: "ピン留めしました")
                        : language.localized(en: "Unpinned", zh: "已取消置顶", ja: "ピン留めを解除しました")
                )
            } catch {
                if let expectedRoot, !isCurrentWorkspace(expectedRoot) { return }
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
                let didTrashOriginal: Bool
                let trashErrorMessage: String?
                let handledByCoordinator = onPromoteToLongNote != nil
                if let onPromoteToLongNote {
                    newURL = try await onPromoteToLongNote(url)
                    let warning = WorkspaceShortNoteCoordinator.shared.consumePromoteTrashWarning(for: url)
                    didTrashOriginal = warning == nil
                    trashErrorMessage = warning
                } else {
                    let report = try await Task.detached(priority: .userInitiated) {
                        try LeafspanShortNoteStore.promoteToLongNoteReport(
                            at: url,
                            workspaceRoot: root,
                            trashOriginal: { _ = try LeafspanCoordinatedFileIO.coordinatedTrash(at: $0) }
                        )
                    }.value
                    newURL = report.url
                    didTrashOriginal = report.didTrashOriginal
                    trashErrorMessage = report.trashErrorMessage
                }
                guard isCurrentWorkspace(root) else { return }
                if didTrashOriginal { mergeSelection.remove(url.standardizedFileURL) }
                reloadNonce &+= 1
                if !handledByCoordinator { onWorkspaceMutated() }
                onOpenFile(newURL)
                onShowMessage(SidebarShortNotesFeedback.promoteMessage(
                    didTrashOriginal: didTrashOriginal,
                    trashErrorMessage: trashErrorMessage,
                    language: language
                ))
            } catch {
                guard isCurrentWorkspace(root) else { return }
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private var mergeConfirmationSheet: some View {
        SidebarShortNotesMergeSheet(
            selectedCount: mergeSelection.count,
            isMerging: mutationGate.isMerging,
            titleInput: $mergeTitleInput,
            removeOriginals: $mergeRemoveOriginals,
            onCancel: { showingMergeSheet = false },
            onConfirm: { title, removeOriginals in
                showingMergeSheet = false
                mergeSelectedShortNotes(title: title, removeOriginals: removeOriginals)
            }
        )
    }

    static func defaultMergeTitle(language: AppLanguage) -> String {
        SidebarShortNotesMergeSheet.defaultTitle(language: language)
    }

    static func mergeCompletionMessage(count: Int, removedOriginals: Bool, failedTrashCount: Int = 0, firstTrashError: String? = nil, language: AppLanguage) -> String {
        SidebarShortNotesMergeSheet.completionMessage(count: count, removedOriginals: removedOriginals, failedTrashCount: failedTrashCount, firstTrashError: firstTrashError, language: language)
    }

    private func presentMergeConfirmation() {
        guard root != nil, mergeSelection.count >= 2, !mutationGate.isMerging else { return }
        mergeTitleInput = Self.defaultMergeTitle(language: language)
        mergeRemoveOriginals = false
        showingMergeSheet = true
    }

    private func mergeSelectedShortNotes(title: String? = nil, removeOriginals: Bool = false) {
        guard let root, mergeSelection.count >= 2 else { return }
        let selectedURLs = unprotectedEntries
            .map(\.url)
            .filter { mergeSelection.contains($0.standardizedFileURL) }
        let mergedCount = selectedURLs.count
        guard mergedCount >= 2, mutationGate.beginMerge() else { return }
        let effectiveTitle = (title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? Self.defaultMergeTitle(language: language)
        Task {
            defer { mutationGate.endMerge() }
            do {
                if let onPrepareReadShortNotes {
                    try await onPrepareReadShortNotes(selectedURLs)
                }
                guard isCurrentWorkspace(root) else { return }
                let report = try await Task.detached(priority: .userInitiated) {
                    try LeafspanShortNoteStore.mergeToLongNoteReport(
                        urls: selectedURLs,
                        title: effectiveTitle,
                        workspaceRoot: root,
                        removeOriginals: removeOriginals
                    )
                }.value
                guard isCurrentWorkspace(root) else { return }
                mergeSelection.removeAll()
                isSelectingForMerge = false
                reloadNonce &+= 1
                onWorkspaceMutated()
                onOpenFile(report.url)
                onShowMessage(
                    Self.mergeCompletionMessage(
                        count: report.mergedCount,
                        removedOriginals: removeOriginals,
                        failedTrashCount: report.failedTrashCount,
                        firstTrashError: report.firstTrashErrorMessage,
                        language: language
                    )
                )
            } catch {
                guard isCurrentWorkspace(root) else { return }
                onShowMessage(error.localizedDescription)
            }
        }
    }

    private func deleteShortNote(_ entry: LeafspanShortNoteStore.Entry) {
        let url = entry.url
        let expectedRoot = root
        guard mutationGate.beginItemMutation(url) else { return }
        Task {
            defer { mutationGate.endItemMutation(url) }
            if let onDeleteShortNote {
                guard await onDeleteShortNote(url) else { return }
                if let expectedRoot, !isCurrentWorkspace(expectedRoot) { return }
                mergeSelection.remove(url.standardizedFileURL)
                reloadNonce &+= 1
                onShowMessage(language.localized(en: "Moved to Trash", zh: "已移至废纸篓", ja: "ゴミ箱に移動しました"))
                return
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    _ = try LeafspanCoordinatedFileIO.coordinatedTrash(at: url)
                }.value
                if let expectedRoot, !isCurrentWorkspace(expectedRoot) { return }
                mergeSelection.remove(url.standardizedFileURL)
                reloadNonce &+= 1
                onWorkspaceMutated()
                onShowMessage(language.localized(en: "Moved to Trash", zh: "已移至废纸篓", ja: "ゴミ箱に移動しました"))
            } catch {
                if let expectedRoot, !isCurrentWorkspace(expectedRoot) { return }
                onShowMessage(error.localizedDescription)
            }
        }
    }

    static func cloudDownloadFeedbackMessage(for result: LeafspanCloudDownloadResult, language: AppLanguage) -> String {
        SidebarShortNotesFeedback.cloudDownloadMessage(for: result, language: language)
    }

    private func downloadEvictedShortNotes() {
        guard let root else { return }
        let folder = root.appendingPathComponent(LeafspanShortNoteParser.folderName, isDirectory: true)
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                LeafspanCloudFileInspector.startDownloadingEvictedItemsDetailed(under: folder)
            }.value
            guard isCurrentWorkspace(root) else { return }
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
                guard isCurrentWorkspace(root) else { return }
                if count > 0 {
                    showsLegacyMigrationBanner = false
                    reloadNonce &+= 1
                    onWorkspaceMutated()
                    onShowMessage(
                        language.localized(
                            en: "Migrated \(count) short notes",
                            zh: "已迁移 \(count) 条短笔记",
                            ja: "\(count) 件のショートノートを移行しました"
                        )
                    )
                }
            } catch {
                guard isCurrentWorkspace(root) else { return }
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
