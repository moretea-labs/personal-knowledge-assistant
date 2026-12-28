import AppKit
import Carbon.HIToolbox
import LeafspanShared
import SwiftUI
import UniformTypeIdentifiers

private struct AttachmentPreviewItem: Identifiable, Equatable {
    let url: URL
    let title: String
    let subtitle: String
    let byteSize: UInt64

    var id: String { url.path }
}

struct GlobalSearchSettingsView: View {
    @AppStorage(GlobalSearchPreferences.enabledKey) private var enabled = false
    @AppStorage(GlobalSearchPreferences.indexedFoldersEnabledKey) private var indexedFoldersEnabled = false
    @AppStorage(GlobalSearchPreferences.shortcutKey) private var shortcut = GlobalSearchShortcut.defaultChoice.rawValue
    @EnvironmentObject private var purchases: ProPurchases
    @ObservedObject private var controller = GlobalSearchController.shared
    @StateObject private var librarySettings = EmbeddedPKSLibrarySettingsModel()
    @State private var showingProUpsell = false
    @State private var showingMaintenanceDetails = false
    @State private var previewAttachment: AttachmentPreviewItem?
    @State private var recording = false
    @State private var recordingMonitor: Any?
    @State private var recordingHint: String?
    @State private var excludedPatterns: [String] = GlobalSearchPreferences.loadExcludedPatterns()
    @State private var newExcludedPattern = ""

    private var chinese: Bool { AppLanguage.current.resolved == .simplifiedChinese }
    private var canAddLibraries: Bool { ProAccess.allows(.indexedLibraries, unlocked: purchases.unlocked) }
    private var isLibraryBusy: Bool {
        librarySettings.workingSourceID != nil
            || librarySettings.isRefreshingAll
            || librarySettings.isAuditingAttachments
            || librarySettings.isRunningMaintenance
    }

    var body: some View {
        Form {
            globalShortcutSection
            searchScopeSection
            excludedFoldersSection
            maintenanceDisclosureSection
        }
        .formStyle(.grouped)
        .padding(.top, 8)
        .onAppear {
            controller.configure()
            excludedPatterns = GlobalSearchPreferences.loadExcludedPatterns()
        }
        .task {
            await librarySettings.reload()
            await librarySettings.refreshDiagnostics()
        }
        .onDisappear { stopRecording() }
        .onChange(of: enabled) { _, newValue in
            if !newValue { stopRecording() }
            controller.configure()
        }
        .sheet(isPresented: $showingProUpsell) {
            ProSettingsView(highlightedFeature: .indexedLibraries)
                .environmentObject(purchases)
        }
        .sheet(item: $previewAttachment) { item in
            AttachmentPreviewSheet(item: item, chinese: chinese)
        }
    }

    private var globalShortcutSection: some View {
        Section {
            Toggle(chinese ? "启用全局搜索快捷键" : "Enable global search shortcut", isOn: $enabled)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(chinese ? "快捷键" : "Shortcut")
                    Spacer(minLength: 8)
                    shortcutPresetButton(.controlOptionP)
                    shortcutPresetButton(.optionSpace)
                    Button {
                        if recording { stopRecording() } else { beginRecording() }
                    } label: {
                        Text(customShortcutButtonTitle)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(recording || isCustomShortcut ? .accentColor : nil)
                    .disabled(!enabled)
                    .accessibilityIdentifier("leafspan-global-search-record-shortcut")
                }

                if recording {
                    Text(chinese ? "同时按下至少两个修饰键和一个按键；按 Esc 取消"
                                 : "Press at least two modifiers and a key; press Esc to cancel.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let recordingHint {
                    Text(recordingHint)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            HStack(spacing: 10) {
                if enabled && !controller.shortcutStatus.isEmpty {
                    Label(
                        controller.shortcutStatus,
                        systemImage: controller.shortcutStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(controller.shortcutStatusIsError ? Color.red : Color.secondary)
                    .accessibilityIdentifier("leafspan-global-search-shortcut-status")
                } else {
                    Text(chinese
                         ? "随时搜索工作区笔记正文、PDF、文件与本机应用。"
                         : "Search active workspace notes, PDFs, files, and apps from anywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(chinese ? "打开全局搜索" : "Open Global Search") {
                    controller.present()
                }
                .controlSize(.small)
                .accessibilityIdentifier("leafspan-global-search-open-from-settings")
            }
        } header: {
            Text(chinese ? "全局搜索" : "Global Search")
        }
    }

    private var searchScopeSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chinese ? "当前工作区（始终免费）" : "Active Workspace (Always Free)")
                        .font(.subheadline.weight(.medium))
                    Text(chinese
                         ? "自动本地检索 Markdown 正文、PDF 与文件名，无需额外索引配置。"
                         : "Instant local search across Markdown content, PDFs, and filenames — no setup required.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !canAddLibraries && librarySettings.sources.isEmpty {
                proAdditionalFoldersCard
            } else {
                additionalLibrariesControls
            }

            if let status = librarySettings.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(librarySettings.statusIsError ? Color.red : Color.secondary)
            }
        } header: {
            Text(chinese ? "搜索范围与扩展资料库" : "Search Scope & Additional Libraries")
        }
    }

    private var excludedFoldersSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField(
                    chinese ? "例如：Archive/、drafts/、*.tmp" : "e.g. Archive/, drafts/, *.tmp",
                    text: $newExcludedPattern
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { addExcludedPattern() }
                .accessibilityIdentifier("leafspan.search.exclude.input")

                Button(chinese ? "添加规则" : "Add") {
                    addExcludedPattern()
                }
                .controlSize(.small)
                .disabled(GlobalSearchPreferences.normalizedExcludedPattern(newExcludedPattern) == nil)
                .accessibilityIdentifier("leafspan.search.exclude.add")
            }

            if excludedPatterns.isEmpty {
                Text(chinese
                     ? "未设置全局排除规则。根目录中的 .leafspanignore 规则仍会自动生效。"
                     : "No global exclusion rules. Rules in .leafspanignore are still applied automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(excludedPatterns.enumerated()), id: \.offset) { index, pattern in
                    HStack(spacing: 8) {
                        Image(systemName: pattern.hasSuffix("/") ? "folder.badge.minus" : "line.3.horizontal.decrease.circle")
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(pattern)
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button(role: .destructive) {
                            removeExcludedPattern(pattern)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help(chinese ? "移除排除规则" : "Remove Exclusion Rule")
                        .accessibilityLabel(chinese ? "移除排除规则" : "Remove Exclusion Rule")
                        .accessibilityIdentifier("leafspan.search.exclude.remove.\(index)")
                    }
                }
                Text(chinese
                     ? "支持文件夹名、相对路径和通配符（与 .leafspanignore 叠加）。额外资料库在下次刷新时生效。"
                     : "Supports folder names, relative paths, and globs (merged with .leafspanignore). Applies to additional libraries on next refresh.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(chinese ? "排除文件夹与规则" : "Excluded Folders & Patterns")
        }
    }

    private func addExcludedPattern() {
        guard let normalized = GlobalSearchPreferences.normalizedExcludedPattern(newExcludedPattern) else {
            return
        }
        var updated = excludedPatterns
        if !updated.contains(normalized) {
            updated.append(normalized)
            GlobalSearchPreferences.saveExcludedPatterns(updated)
            excludedPatterns = GlobalSearchPreferences.loadExcludedPatterns()
        }
        newExcludedPattern = ""
    }

    private func removeExcludedPattern(_ pattern: String) {
        let updated = excludedPatterns.filter { $0 != pattern }
        GlobalSearchPreferences.saveExcludedPatterns(updated)
        excludedPatterns = GlobalSearchPreferences.loadExcludedPatterns()
    }

    private var proAdditionalFoldersCard: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "folder.badge.magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(chinese ? "扩展多目录离线全文搜索" : "Multi-Folder Full-Text Search")
                        .font(.subheadline.weight(.semibold))
                    LeafspanProBadge(compact: true)
                }
                Text(chinese
                     ? "一次买断 Pro，可将任意额外本地文件夹纳入离线全文与 PDF 索引。"
                     : "Add extra local folders to Leafspan's instant offline full-text & PDF index with one-time Pro.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(chinese ? "添加文件夹…" : "Add Folder…") {
                showingProUpsell = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("leafspan.search.library.addFolderPro")
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var additionalLibrariesControls: some View {
        Toggle(
            chinese ? "搜索额外资料库文件夹" : "Search additional library folders",
            isOn: $indexedFoldersEnabled
        )

        Toggle(
            chinese ? "索引额外资料库中的 PDF 正文" : "Index PDF text in additional libraries",
            isOn: Binding(
                get: { librarySettings.pdfContentIndexingEnabled },
                set: { librarySettings.setPDFContentIndexingEnabled($0) }
            )
        )
        Text(chinese
             ? "离线提取 PDF 内嵌文本（不上传、不执行 OCR），下次刷新时生效。"
             : "Extracts embedded PDF text locally (no uploads, no OCR). Applies on next refresh.")
            .font(.caption)
            .foregroundStyle(.secondary)

        if librarySettings.sources.isEmpty {
            Text(chinese ? "尚未添加额外资料库文件夹。" : "No additional library folders added yet.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(librarySettings.sources) { source in
                librarySourceRow(source)
            }
        }

        HStack(spacing: 10) {
            Button {
                if canAddLibraries {
                    chooseLibraryFolder()
                } else {
                    showingProUpsell = true
                }
            } label: {
                HStack(spacing: 5) {
                    Text(chinese ? "添加文件夹…" : "Add Folder…")
                    if purchases.shouldShowBadge(for: .indexedLibraries) {
                        LeafspanProBadge(compact: true)
                    }
                }
            }
            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)

            if !librarySettings.sources.isEmpty {
                Button(chinese ? "全部刷新" : "Refresh All") {
                    Task { await librarySettings.refreshAll() }
                }
                .disabled(librarySettings.isRefreshingAll || librarySettings.workingSourceID != nil)
            }

            if librarySettings.isRefreshingAll {
                ProgressView().controlSize(.small)
            }

            Spacer(minLength: 0)

            if librarySettings.indexDatabaseBytes > 0 {
                Text(chinese ? "索引 \(formatBytes(librarySettings.indexDatabaseBytes))"
                             : "Index \(formatBytes(librarySettings.indexDatabaseBytes))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func librarySourceRow(_ source: EmbeddedPKSLibrarySource) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name).lineLimit(1)
                Text(source.lastKnownPath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            if librarySettings.workingSourceID == source.id {
                ProgressView().controlSize(.small)
            }
            Button {
                Task { _ = try? await librarySettings.refresh(source) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(chinese ? "刷新索引" : "Refresh Index")
            .accessibilityLabel(chinese ? "刷新索引" : "Refresh Index")
            .accessibilityIdentifier("leafspan.search.library.refresh.\(source.id)")
            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)

            Button(role: .destructive) {
                Task { await librarySettings.remove(source) }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help(chinese ? "移除资料库" : "Remove Library")
            .accessibilityLabel(chinese ? "移除资料库" : "Remove Library")
            .accessibilityIdentifier("leafspan.search.library.remove.\(source.id)")
            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)
        }
    }

    private var maintenanceDisclosureSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showingMaintenanceDetails) {
                maintenanceDetailsContent
            } label: {
                HStack {
                    Text(chinese ? "索引维护、缓存与附件巡检" : "Index Health, Storage & Attachments")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    Text(maintenanceSummaryBadge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("leafspan.search.maintenance.disclosure")
        } header: {
            Text(chinese ? "高级维护" : "Advanced")
        }
    }

    @ViewBuilder
    private var maintenanceDetailsContent: some View {
        Toggle(
            chinese ? "自动维护（默认开启）" : "Automatic maintenance",
            isOn: Binding(
                get: { librarySettings.maintenanceStatus.autoMaintenanceEnabled },
                set: { librarySettings.setAutoMaintenanceEnabled($0) }
            )
        )

        if let inventory = librarySettings.storageInventory {
            HStack {
                Text(chinese ? "原始文档（不纳入清理）" : "Original Documents (Never Deleted)")
                Spacer()
                Text("\(formatBytes(inventory.canonicalDocumentsBytes)) (\(inventory.canonicalDocumentCount))")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            HStack {
                Text(chinese ? "可清理派生数据" : "Reclaimable Derived Data")
                Spacer()
                Text(formatBytes(inventory.reclaimableBytes))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            Text(chinese
                 ? "索引 \(formatBytes(inventory.indexBytes)) · 缓存 \(formatBytes(inventory.cacheBytes)) · 历史/回收站 \(formatBytes(inventory.historyBytes)) · 临时 \(formatBytes(inventory.tempFilesBytes))"
                 : "Index \(formatBytes(inventory.indexBytes)) · Caches \(formatBytes(inventory.cacheBytes)) · History/Trash \(formatBytes(inventory.historyBytes)) · Temp \(formatBytes(inventory.tempFilesBytes))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }

        let mStatus = librarySettings.maintenanceStatus
        let lastSuccessText = mStatus.lastSuccessAt.map {
            DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short)
        } ?? (chinese ? "尚未执行" : "Never")
        Text(chinese
             ? "上次维护：\(lastSuccessText) · 待下载：\(mStatus.deferredCount) · 完整性：\(integrityLabel(mStatus.lastIntegrityStatus))"
             : "Last run: \(lastSuccessText) · Deferred: \(mStatus.deferredCount) · Integrity: \(integrityLabel(mStatus.lastIntegrityStatus))")
            .font(.caption2)
            .foregroundStyle(.secondary)

        if let err = mStatus.lastErrorSummary, !err.isEmpty {
            Text(chinese ? "最近错误：\(err)" : "Last error: \(err)")
                .font(.caption2)
                .foregroundStyle(.red)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(chinese ? "清理缓存" : "Clear Caches") {
                    Task { await librarySettings.clearRebuildableCaches() }
                }
                Button(chinese ? "优化索引" : "Optimize Index") {
                    Task { await librarySettings.optimizeIndexStorage() }
                }
                Button(chinese ? "完整性检查" : "Check Integrity") {
                    Task { await librarySettings.checkIndexIntegrity() }
                }
            }
            HStack(spacing: 8) {
                Button(chinese ? "重建索引" : "Rebuild Index") {
                    Task { await librarySettings.rebuildIndex() }
                }
                Button(chinese ? "检查孤立附件" : "Check Orphaned Attachments") {
                    Task { await librarySettings.auditOrphanedAttachments() }
                }
                .disabled(librarySettings.sources.isEmpty)
                Button(chinese ? "导出本地诊断" : "Export Local Diagnostics") {
                    Task { await exportLocalDiagnostics() }
                }
                .accessibilityIdentifier("leafspan.settings.exportDiagnostics")
                if librarySettings.isAuditingAttachments || librarySettings.isRunningMaintenance {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .controlSize(.small)
        .disabled(isLibraryBusy)

        orphanedAttachmentsBlock
        trashedAttachmentsBlock

        Text(chinese
             ? "诊断仅保留在本地，不上传任何文档正文或个人路径。"
             : "Diagnostics stay on your Mac; no document content or paths are ever uploaded.")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    @MainActor
    private func exportLocalDiagnostics() async {
        await librarySettings.refreshDiagnostics()
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? "1.6"
        let build = (info?["CFBundleVersion"] as? String) ?? "1"
        let text = librarySettings.buildDiagnosticsExportText(
            chinese: chinese,
            appVersion: "\(short) (\(build))",
            proActive: purchases.unlocked || ProAccess.isLocalQA
        )
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "leafspan-diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? LeafspanCoordinatedFileIO.coordinatedWrite(Data(text.utf8), to: url)
    }

    @ViewBuilder
    private var orphanedAttachmentsBlock: some View {
        if let report = librarySettings.lastAttachmentAuditReport, report.isAuditIncomplete {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: report.isCloudAuditIncomplete ? "icloud.and.arrow.down" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(EmbeddedPKSLibrarySettingsModel.attachmentAuditStatusMessage(
                    report: report,
                    language: AppLanguage.current.resolved
                ))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityIdentifier("leafspan.search.audit.incompleteBanner")
        }
        if !librarySettings.orphanedAttachmentEntries.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(librarySettings.orphanedAttachmentEntries.prefix(5)) { entry in
                    let item = entry.attachment
                    HStack(spacing: 6) {
                        Text("• \(item.relativePath) (\(formatBytes(item.byteSize)))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button(chinese ? "预览" : "Preview") {
                            previewAttachment = AttachmentPreviewItem(
                                url: item.url,
                                title: item.url.lastPathComponent,
                                subtitle: item.relativePath,
                                byteSize: item.byteSize
                            )
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        Button(chinese ? "移入回收站" : "Move to Trash") {
                            Task { await librarySettings.moveOrphanedAttachmentToTrash(entry) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    }
                }
                if librarySettings.orphanedAttachmentEntries.count > 5 {
                    Text(chinese
                         ? "另有 \(librarySettings.orphanedAttachmentEntries.count - 5) 个未显示…"
                         : "and \(librarySettings.orphanedAttachmentEntries.count - 5) more…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var trashedAttachmentsBlock: some View {
        if !librarySettings.trashedAttachmentEntries.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(chinese ? "附件回收站（可恢复）" : "Attachment Recycle Bin (Recoverable)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(librarySettings.trashedAttachmentEntries.prefix(5)) { entry in
                    let rec = entry.trashed.record
                    HStack(spacing: 6) {
                        Text("• \(rec.originalRelativePath) (\(formatBytes(rec.byteSize)))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button(chinese ? "预览" : "Preview") {
                            previewAttachment = AttachmentPreviewItem(
                                url: entry.trashed.trashedFileURL,
                                title: rec.fileName,
                                subtitle: rec.originalRelativePath,
                                byteSize: rec.byteSize
                            )
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        Button(chinese ? "恢复" : "Restore") {
                            Task { await librarySettings.restoreTrashedAttachment(entry) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    }
                }
            }
        }
    }

    private var activePreset: GlobalSearchShortcut? {
        GlobalSearchShortcut(rawValue: shortcut)
    }

    private var isCustomShortcut: Bool {
        activePreset == nil
    }

    private var customShortcutButtonTitle: String {
        if recording {
            return chinese ? "按下快捷键…" : "Press keys…"
        }
        if isCustomShortcut {
            return GlobalSearchKeyBinding.resolved(shortcut).label
        }
        return chinese ? "自定义…" : "Custom…"
    }

    private func shortcutPresetButton(_ preset: GlobalSearchShortcut) -> some View {
        let selected = !recording && activePreset == preset
        return Button {
            stopRecording()
            recordingHint = nil
            let accepted = controller.applyPresetShortcut(preset)
            if accepted {
                shortcut = preset.rawValue
            } else {
                recordingHint = chinese
                    ? "\(preset.label) 已被其他应用占用，原快捷键已保留"
                    : "\(preset.label) is in use by another app; previous shortcut kept."
            }
        } label: {
            Text(preset.label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium, design: .monospaced))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(selected ? .accentColor : nil)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier("leafspan-global-search-preset-\(preset.rawValue)")
    }

    private var maintenanceSummaryBadge: String {
        if let inventory = librarySettings.storageInventory, inventory.reclaimableBytes > 0 {
            return chinese
                ? "可清理 \(formatBytes(inventory.reclaimableBytes))"
                : "\(formatBytes(inventory.reclaimableBytes)) reclaimable"
        }
        return integrityLabel(librarySettings.maintenanceStatus.lastIntegrityStatus)
    }

    private func integrityLabel(_ status: LeafspanIntegrityStatus) -> String {
        switch status {
        case .healthy: return chinese ? "正常" : "Healthy"
        case .corrupt: return chinese ? "异常" : "Corrupt"
        case .unavailable: return chinese ? "不可用" : "Unavailable"
        case .unknown: return chinese ? "自动维护" : "Auto"
        }
    }

    private func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(
            fromByteCount: Int64(min(bytes, UInt64(Int64.max))),
            countStyle: .file
        )
    }

    private func chooseLibraryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = chinese ? "添加" : "Add"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let workspace = (NSApplication.shared.delegate as? PKSNotesAppDelegate)?.notesModel?.root
        Task {
            let registered = await librarySettings.add(folder: folder, excludingWorkspace: workspace)
            if registered { indexedFoldersEnabled = true }
        }
    }

    private func beginRecording() {
        stopRecording()
        recordingHint = nil
        recording = true
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            guard let binding = GlobalSearchKeyBinding.captured(event) else {
                recordingHint = chinese
                    ? "请使用至少两个修饰键，避免与系统快捷键冲突"
                    : "Use at least two modifiers to avoid system shortcuts."
                return nil
            }
            let accepted = controller.applyRecordedShortcut(binding)
            if accepted {
                shortcut = binding.storedValue
                recordingHint = nil
            } else {
                recordingHint = chinese
                    ? "快捷键被占用，原快捷键已保留"
                    : "Shortcut unavailable; previous shortcut retained."
            }
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
            self.recordingMonitor = nil
        }
        recording = false
    }
}

enum AttachmentPreviewImageLoader {
    static func isCloudEvicted(_ url: URL) -> Bool {
        WorkspaceFiles.isDataless(url) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url)
    }

    static func loadImage(at url: URL) -> NSImage? {
        guard !isCloudEvicted(url) else { return nil }
        return NSImage(contentsOf: url)
    }
}

private struct AttachmentPreviewSheet: View {
    let item: AttachmentPreviewItem
    let chinese: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.headline)
                    Text(item.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(ByteCountFormatter.string(
                    fromByteCount: Int64(min(item.byteSize, UInt64(Int64.max))),
                    countStyle: .file
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if AttachmentPreviewImageLoader.isCloudEvicted(item.url) {
                HStack(spacing: 10) {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chinese ? "此附件仅在 iCloud 中" : "Stored in iCloud")
                            .font(.subheadline.weight(.medium))
                        Text(chinese
                            ? "尚未下载到本地，请在 Finder 中下载后再预览。"
                            : "Not downloaded locally. Download it in Finder to preview.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if let image = AttachmentPreviewImageLoader.loadImage(at: item.url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 460, maxHeight: 320)
                    .frame(maxWidth: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable()
                        .frame(width: 40, height: 40)
                    Text(item.url.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button(chinese ? "在 Finder 中显示" : "Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                Spacer()
                Button(chinese ? "关闭" : "Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 420)
    }
}
