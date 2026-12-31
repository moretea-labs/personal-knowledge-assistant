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
    @Environment(\.notesLanguage) private var language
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

    private var canAddLibraries: Bool { ProAccess.allows(.indexedLibraries, unlocked: purchases.unlocked) }
    private var isLibraryBusy: Bool {
        librarySettings.workingSourceID != nil
            || librarySettings.isRefreshingAll
            || librarySettings.isAuditingAttachments
            || librarySettings.isRunningMaintenance
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(language.text("Search"))
                    .font(.system(size: 18, weight: .semibold))
                Text(GlobalSearchSettingsCopy.globalSearchSubtitle(language))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 6)

            Form {
                globalShortcutSection
                searchScopeSection
                excludedFoldersSection
                maintenanceDisclosureSection
            }
            .formStyle(.grouped)
        }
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
            AttachmentPreviewSheet(item: item, language: language)
        }
    }

    private var globalShortcutSection: some View {
        Section {
            Toggle(GlobalSearchSettingsCopy.enableShortcut(language), isOn: $enabled)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(GlobalSearchSettingsCopy.shortcutLabel(language))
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
                    Text(GlobalSearchSettingsCopy.recordingHint(language))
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
                    Text(GlobalSearchSettingsCopy.globalSearchSubtitle(language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(GlobalSearchSettingsCopy.openGlobalSearch(language)) {
                    controller.present()
                }
                .controlSize(.small)
                .accessibilityIdentifier("leafspan-global-search-open-from-settings")
            }
        } header: {
            Text(GlobalSearchSettingsCopy.globalSearchHeader(language))
        }
    }

    private var searchScopeSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(GlobalSearchSettingsCopy.activeWorkspaceTitle(language))
                        .font(.subheadline.weight(.medium))
                    Text(GlobalSearchSettingsCopy.activeWorkspaceSubtitle(language))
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
            Text(GlobalSearchSettingsCopy.searchScopeHeader(language))
        }
    }

    private var excludedFoldersSection: some View {
        Section {
            HStack(spacing: 8) {
                TextField(
                    GlobalSearchSettingsCopy.exclusionPlaceholder(language),
                    text: $newExcludedPattern
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { addExcludedPattern() }
                .accessibilityIdentifier("leafspan.search.exclude.input")

                Button(GlobalSearchSettingsCopy.addRule(language)) {
                    addExcludedPattern()
                }
                .controlSize(.small)
                .disabled(GlobalSearchPreferences.normalizedExcludedPattern(newExcludedPattern) == nil)
                .accessibilityIdentifier("leafspan.search.exclude.add")
            }

            if excludedPatterns.isEmpty {
                Text(GlobalSearchSettingsCopy.noExclusionRules(language))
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
                        .help(GlobalSearchSettingsCopy.removeExclusionRule(language))
                        .accessibilityLabel(GlobalSearchSettingsCopy.removeExclusionRule(language))
                        .accessibilityIdentifier("leafspan.search.exclude.remove.\(index)")
                    }
                }
                Text(GlobalSearchSettingsCopy.exclusionRulesNote(language))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(GlobalSearchSettingsCopy.excludedFoldersHeader(language))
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
                    Text(GlobalSearchSettingsCopy.proMultiFolderTitle(language))
                        .font(.subheadline.weight(.semibold))
                    LeafspanProBadge(compact: true)
                }
                Text(GlobalSearchSettingsCopy.proMultiFolderBody(language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(GlobalSearchSettingsCopy.addFolder(language)) {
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
            GlobalSearchSettingsCopy.searchAdditionalFolders(language),
            isOn: $indexedFoldersEnabled
        )

        Toggle(
            GlobalSearchSettingsCopy.indexAdditionalPDFText(language),
            isOn: Binding(
                get: { librarySettings.pdfContentIndexingEnabled },
                set: { librarySettings.setPDFContentIndexingEnabled($0) }
            )
        )
        Text(GlobalSearchSettingsCopy.indexAdditionalPDFNote(language))
            .font(.caption)
            .foregroundStyle(.secondary)

        if librarySettings.sources.isEmpty {
            Text(GlobalSearchSettingsCopy.noAdditionalFolders(language))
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
                    Text(GlobalSearchSettingsCopy.addFolder(language))
                    if purchases.shouldShowBadge(for: .indexedLibraries) {
                        LeafspanProBadge(compact: true)
                    }
                }
            }
            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)

            if !librarySettings.sources.isEmpty {
                Button(GlobalSearchSettingsCopy.refreshAll(language)) {
                    Task { await librarySettings.refreshAll() }
                }
                .disabled(librarySettings.isRefreshingAll || librarySettings.workingSourceID != nil)
            }

            if librarySettings.isRefreshingAll {
                ProgressView().controlSize(.small)
            }

            Spacer(minLength: 0)

            if librarySettings.indexDatabaseBytes > 0 {
                Text(GlobalSearchSettingsCopy.indexSize(formatBytes(librarySettings.indexDatabaseBytes), language: language))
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
            .help(GlobalSearchSettingsCopy.refreshIndex(language))
            .accessibilityLabel(GlobalSearchSettingsCopy.refreshIndex(language))
            .accessibilityIdentifier("leafspan.search.library.refresh.\(source.id)")
            .disabled(librarySettings.workingSourceID != nil || librarySettings.isRefreshingAll)

            Button(role: .destructive) {
                Task { await librarySettings.remove(source) }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help(GlobalSearchSettingsCopy.removeLibrary(language))
            .accessibilityLabel(GlobalSearchSettingsCopy.removeLibrary(language))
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
                    Text(GlobalSearchSettingsCopy.maintenanceTitle(language))
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    Text(maintenanceSummaryBadge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("leafspan.search.maintenance.disclosure")
        } header: {
            Text(GlobalSearchSettingsCopy.advancedHeader(language))
        }
    }

    @ViewBuilder
    private var maintenanceDetailsContent: some View {
        Toggle(
            GlobalSearchSettingsCopy.automaticMaintenance(language),
            isOn: Binding(
                get: { librarySettings.maintenanceStatus.autoMaintenanceEnabled },
                set: { librarySettings.setAutoMaintenanceEnabled($0) }
            )
        )

        if let inventory = librarySettings.storageInventory {
            HStack {
                Text(GlobalSearchSettingsCopy.originalDocuments(language))
                Spacer()
                Text("\(formatBytes(inventory.canonicalDocumentsBytes)) (\(inventory.canonicalDocumentCount))")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            HStack {
                Text(GlobalSearchSettingsCopy.reclaimableDerivedData(language))
                Spacer()
                Text(formatBytes(inventory.reclaimableBytes))
                    .foregroundStyle(.secondary)
            }
            .font(.caption)

            Text(GlobalSearchSettingsCopy.storageBreakdown(
                index: formatBytes(inventory.indexBytes),
                caches: formatBytes(inventory.cacheBytes),
                history: formatBytes(inventory.historyBytes),
                temp: formatBytes(inventory.tempFilesBytes),
                language: language
            ))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }

        let mStatus = librarySettings.maintenanceStatus
        let lastSuccessText = mStatus.lastSuccessAt.map {
            DateFormatter.localizedString(from: $0, dateStyle: .short, timeStyle: .short)
        } ?? GlobalSearchSettingsCopy.neverRun(language)
        Text(GlobalSearchSettingsCopy.maintenanceSummaryLine(
            lastRun: lastSuccessText,
            deferred: mStatus.deferredCount,
            integrity: integrityLabel(mStatus.lastIntegrityStatus),
            language: language
        ))
            .font(.caption2)
            .foregroundStyle(.secondary)

        if let err = mStatus.lastErrorSummary, !err.isEmpty {
            Text(GlobalSearchSettingsCopy.lastError(err, language: language))
                .font(.caption2)
                .foregroundStyle(.red)
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(GlobalSearchSettingsCopy.clearCaches(language)) {
                    Task { await librarySettings.clearRebuildableCaches() }
                }
                Button(GlobalSearchSettingsCopy.optimizeIndex(language)) {
                    Task { await librarySettings.optimizeIndexStorage() }
                }
                Button(GlobalSearchSettingsCopy.checkIntegrity(language)) {
                    Task { await librarySettings.checkIndexIntegrity() }
                }
            }
            HStack(spacing: 8) {
                Button(GlobalSearchSettingsCopy.rebuildIndex(language)) {
                    Task { await librarySettings.rebuildIndex() }
                }
                Button(GlobalSearchSettingsCopy.checkOrphanedAttachments(language)) {
                    Task { await librarySettings.auditOrphanedAttachments() }
                }
                .disabled(librarySettings.sources.isEmpty)
                Button(GlobalSearchSettingsCopy.exportLocalDiagnostics(language)) {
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

        Text(GlobalSearchSettingsCopy.diagnosticsPrivacyNote(language))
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
            language: language,
            appVersion: "\(short) (\(build))",
            proActive: purchases.unlocked || ProAccess.isLocalQA
        )
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "leafspan-diagnostics.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(text.utf8), to: url)
            librarySettings.reportStatus(
                EmbeddedLibraryStatusCopy.diagnosticsExported(url.lastPathComponent, language: language),
                isError: false
            )
        } catch {
            librarySettings.reportStatus(
                EmbeddedLibraryStatusCopy.diagnosticsExportFailed(language),
                isError: true
            )
        }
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
                    language: language.resolved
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
                        Button(GlobalSearchSettingsCopy.preview(language)) {
                            previewAttachment = AttachmentPreviewItem(
                                url: item.url,
                                title: item.url.lastPathComponent,
                                subtitle: item.relativePath,
                                byteSize: item.byteSize
                            )
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        Button(GlobalSearchSettingsCopy.moveToTrash(language)) {
                            Task { await librarySettings.moveOrphanedAttachmentToTrash(entry) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .disabled(isLibraryBusy)
                    }
                }
                if librarySettings.orphanedAttachmentEntries.count > 5 {
                    Text(GlobalSearchSettingsCopy.moreOrphanedCount(
                        librarySettings.orphanedAttachmentEntries.count - 5,
                        language: language
                    ))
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
                Text(GlobalSearchSettingsCopy.recycleBinHeader(language))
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
                        Button(GlobalSearchSettingsCopy.preview(language)) {
                            previewAttachment = AttachmentPreviewItem(
                                url: entry.trashed.trashedFileURL,
                                title: rec.fileName,
                                subtitle: rec.originalRelativePath,
                                byteSize: rec.byteSize
                            )
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        Button(GlobalSearchSettingsCopy.restore(language)) {
                            Task { await librarySettings.restoreTrashedAttachment(entry) }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .disabled(isLibraryBusy)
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
            return GlobalSearchSettingsCopy.pressKeys(language)
        }
        if isCustomShortcut {
            return GlobalSearchKeyBinding.resolved(shortcut).label
        }
        return GlobalSearchSettingsCopy.customShortcut(language)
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
                recordingHint = GlobalSearchSettingsCopy.presetInUse(preset.label, language: language)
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
            return GlobalSearchSettingsCopy.reclaimableBadge(formatBytes(inventory.reclaimableBytes), language: language)
        }
        return integrityLabel(librarySettings.maintenanceStatus.lastIntegrityStatus)
    }

    private func integrityLabel(_ status: LeafspanIntegrityStatus) -> String {
        GlobalSearchSettingsCopy.integrityLabel(status, language: language)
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
        panel.prompt = GlobalSearchSettingsCopy.openPanelAddPrompt(language)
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
                recordingHint = GlobalSearchSettingsCopy.requireTwoModifiersHint(language)
                return nil
            }
            let accepted = controller.applyRecordedShortcut(binding)
            if accepted {
                shortcut = binding.storedValue
                recordingHint = nil
            } else {
                recordingHint = GlobalSearchSettingsCopy.shortcutUnavailableHint(language)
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
    let language: AppLanguage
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
                        Text(GlobalSearchSettingsCopy.storedInCloudTitle(language))
                            .font(.subheadline.weight(.medium))
                        Text(GlobalSearchSettingsCopy.storedInCloudBody(language))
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
                Button(GlobalSearchSettingsCopy.revealInFinder(language)) {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
                Spacer()
                Button(GlobalSearchSettingsCopy.close(language)) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 420)
    }
}
