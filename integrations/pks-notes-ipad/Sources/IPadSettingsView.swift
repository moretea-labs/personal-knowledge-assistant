import LeafspanShared
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum IPadSettingsFeatureGuideFollowUp: Equatable {
    case showProPaywall
    case createStarterGuide
}

enum IPadSettingsFeatureGuideResolution: Equatable {
    case presentProPaywall
    case createStarterGuideAndDismissSettings
    case dismissSettingsAndOpenWorkspacePicker
}

enum IPadSettingsFeatureGuideFollowUpPlanner {
    static func consumeFollowUp(
        _ pending: inout IPadSettingsFeatureGuideFollowUp?,
        hasWorkspaceRoot: Bool
    ) -> IPadSettingsFeatureGuideResolution? {
        guard let next = pending else { return nil }
        pending = nil
        switch next {
        case .showProPaywall:
            return .presentProPaywall
        case .createStarterGuide:
            return hasWorkspaceRoot
                ? .createStarterGuideAndDismissSettings
                : .dismissSettingsAndOpenWorkspacePicker
        }
    }
}

enum IPadSettingsMaintenanceHelper {
    enum DiagnosticsExportError: LocalizedError, Equatable {
        case symlinkTargetRejected

        var errorDescription: String? {
            switch self {
            case .symlinkTargetRejected:
                return String(localized: "Diagnostics export failed")
            }
        }
    }

    static let diagnosticsFilename = "leafspan-diagnostics.txt"

    static func writeDiagnostics(
        _ text: String,
        to directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(diagnosticsFilename)
        guard !LeafspanPathSecurity.isSymbolicLink(at: url) else {
            throw DiagnosticsExportError.symlinkTargetRejected
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(Data(text.utf8), to: url)
        return url
    }

    static func formattedClearedCacheMessage(reclaimedBytes: UInt64) -> String {
        guard reclaimedBytes > 0 else {
            return String(localized: "Cleared thumbnail cache")
        }
        let sizeText = ByteCountFormatter.string(
            fromByteCount: Int64(min(reclaimedBytes, UInt64(Int64.max))),
            countStyle: .file
        )
        return String(format: String(localized: "Cleared thumbnail cache (%@)"), sizeText)
    }
}

struct IPadSettingsView: View {
    @EnvironmentObject private var appearance: IPadAppearanceStore
    @EnvironmentObject private var appLock: IPadAppLockController
    @EnvironmentObject private var spotlight: IPadCoreSpotlightIndexer
    @EnvironmentObject private var workspace: IPadWorkspaceCoordinator
    @EnvironmentObject private var platform: IPadPlatformServices
    @EnvironmentObject private var purchases: LeafspanProPurchases
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @AppStorage("leafspan.ipad.pdfDarkComfort") private var pdfDarkComfort = false
    @AppStorage("leafspan.ipad.pdfDarkFollowsAppearance") private var pdfDarkFollowsAppearance = false
    @AppStorage("leafspan.ipad.fingerDraws") private var fingerDrawsPreference = false
    @AppStorage("leafspan.ipad.pixelEraser") private var pixelEraserPreference = false
    @AppStorage("leafspan.ipad.eraserAutoReturn") private var eraserAutoReturnPreference = false
    @AppStorage("leafspan.ipad.pdfInkPencilOnly") private var pdfInkPencilOnly = true
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey) private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    private enum ThemeImportMode {
        case leafspanTheme
        case typoraCSS
    }

    private struct TyporaImportReportItem: Identifiable {
        let id = UUID()
        let result: TyporaThemeConversionResult
    }

    @State private var showingThemeImporter = false
    @State private var themeImportMode: ThemeImportMode = .leafspanTheme
    @State private var typoraImportReport: TyporaImportReportItem?
    @State private var showingProPaywall = false
    @State private var showingFeatureGuide = false
    @State private var pendingFeatureGuideFollowUp: IPadSettingsFeatureGuideFollowUp?
    @State private var exportedTemplateShare: IPadShareRequest?
    @State private var statusBanner: String?
    @State private var isClearingCache = false
    @State private var errorTitle: String = String(localized: "Action Failed")
    @State private var errorMessage: String?

    private var isProActive: Bool {
        purchases.unlocked || purchases.isLocalQA
    }

    private var studyLanguage: LeafspanStudyLanguage {
        LeafspanStudyLanguage.resolve(locale: locale)
    }

    private static var themeImportTypes: [UTType] {
        var types: [UTType] = [.json, .plainText, .data]
        if let custom = UTType(filenameExtension: LeafspanCommunityTheme.fileExtension) {
            types.insert(custom, at: 0)
        }
        return types
    }

    private static var typoraImportTypes: [UTType] {
        var types: [UTType] = [.plainText]
        if let css = UTType(filenameExtension: "css") {
            types.insert(css, at: 0)
        }
        return types
    }

    var body: some View {
        NavigationStack {
            List {
                if !isProActive {
                    proSpotlightSection
                }
                appearanceSection
                markdownEditorSection
                communityThemesSection
                pdfReadingSection
                handwritingSection
                workspaceSection
                privacySection
                helpSection
                proSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(String(localized: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: appearance.colorSchemePreference)
            .sensoryFeedback(.selection, trigger: appearance.themeSelection)
            .sensoryFeedback(.selection, trigger: editorEngineModeRaw)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("leafspan.settings.done")
                }
            }
            .overlay(alignment: .bottom) {
                if let statusBanner {
                    Text(statusBanner)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: Capsule(style: .continuous))
                        .overlay(Capsule(style: .continuous).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .fileImporter(
                isPresented: $showingThemeImporter,
                allowedContentTypes: themeImportMode == .typoraCSS ? Self.typoraImportTypes : Self.themeImportTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let fileURL = urls.first else { return }
                    do {
                        if fileURL.pathExtension.lowercased() == "css" || themeImportMode == .typoraCSS {
                            let converted = try appearance.importTyporaCSS(from: fileURL)
                            typoraImportReport = TyporaImportReportItem(result: converted)
                            showStatus(String(
                                format: String(localized: "Imported %@ (%lld rules mapped, %lld skipped)"),
                                converted.theme.name,
                                Int64(converted.mappedRules.count),
                                Int64(converted.skippedRules.count)
                            ))
                        } else {
                            let imported = try appearance.importCommunityTheme(from: fileURL)
                            showStatus(String(format: String(localized: "Imported theme \"%@\""), imported.name))
                        }
                    } catch {
                        presentError(appearance.localizedThemeError(error, locale: locale), title: String(localized: "Theme Error"))
                    }
                case .failure(let error):
                    presentError(appearance.localizedThemeError(error, locale: locale), title: String(localized: "Theme Error"))
                }
            }
            .sheet(isPresented: $showingFeatureGuide, onDismiss: {
                handleFeatureGuideDismissed()
            }) {
                IPadFeatureGuideView(
                    onCreateStarterGuide: {
                        pendingFeatureGuideFollowUp = .createStarterGuide
                        showingFeatureGuide = false
                    },
                    onShowProPaywall: {
                        pendingFeatureGuideFollowUp = .showProPaywall
                        showingFeatureGuide = false
                    }
                )
                .environmentObject(appearance)
            }
            .sheet(isPresented: $showingProPaywall) {
                IPadProPaywallView()
                    .environmentObject(purchases)
                    .environmentObject(appearance)
            }
            .sheet(item: $typoraImportReport) { item in
                NavigationStack {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.result.theme.name)
                                    .font(.headline)
                                Text(studyLanguage.localized(
                                    en: "\(item.result.mappedRules.count) rules mapped, \(item.result.skippedRules.count) skipped",
                                    zh: "已映射 \(item.result.mappedRules.count) 条规则，跳过 \(item.result.skippedRules.count) 条",
                                    ja: "\(item.result.mappedRules.count) 件変換、\(item.result.skippedRules.count) 件スキップ"
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                        if !item.result.mappedRules.isEmpty {
                            Section(studyLanguage.localized(
                                en: "Mapped Rules",
                                zh: "已映射规则",
                                ja: "変換されたルール"
                            )) {
                                ForEach(Array(item.result.mappedRules.enumerated()), id: \.offset) { _, rule in
                                    Text(rule)
                                        .font(.caption)
                                }
                            }
                        }
                        if !item.result.skippedRules.isEmpty {
                            Section(studyLanguage.localized(
                                en: "Skipped Rules",
                                zh: "已跳过规则",
                                ja: "スキップされたルール"
                            )) {
                                ForEach(Array(item.result.skippedRules.enumerated()), id: \.offset) { _, rule in
                                    Text(rule)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .navigationTitle(studyLanguage.localized(
                        en: "Typora Import Report",
                        zh: "Typora 导入报告",
                        ja: "Typora インポートレポート"
                    ))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(String(localized: "Done")) {
                                typoraImportReport = nil
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
            }
            .sheet(item: $exportedTemplateShare) { request in
                IPadActivityView(items: request.items)
            }
            .alert(
                errorTitle,
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button(String(localized: "OK"), role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear {
                appearance.reloadCommunityThemes()
                workspace.refreshTrashedItemCount()
            }
        }
    }

    private func handleFeatureGuideDismissed() {
        guard let resolution = IPadSettingsFeatureGuideFollowUpPlanner.consumeFollowUp(
            &pendingFeatureGuideFollowUp,
            hasWorkspaceRoot: workspace.root != nil
        ) else { return }

        switch resolution {
        case .presentProPaywall:
            showingProPaywall = true
        case .createStarterGuideAndDismissSettings:
            let selectedLanguage = studyLanguage
            dismiss()
            Task { @MainActor [workspace] in
                _ = await workspace.createStarterGuide(language: selectedLanguage)
            }
        case .dismissSettingsAndOpenWorkspacePicker:
            dismiss()
            Task { @MainActor [platform] in
                try? await Task.sleep(for: .milliseconds(350))
                platform.requestWorkspacePicker()
            }
        }
    }

    @ViewBuilder
    private var proSpotlightSection: some View {
        Section {
            Button {
                showingProPaywall = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(appearance.theme.accent)
                        .frame(width: 34, height: 34)
                        .background(appearance.theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(String(localized: "Leafspan Pro"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(appearance.theme.ink)
                            LeafspanProBadge(compact: true)
                        }
                        Text(LeafspanProAccess.pricingReassurance(language: studyLanguage))
                            .font(.caption)
                            .foregroundStyle(appearance.theme.secondaryInk)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appearance.theme.mutedInk)
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("leafspan.settings.proBanner")
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        Section(String(localized: "Appearance")) {
            Picker(
                String(localized: "Appearance Mode"),
                selection: Binding(get: { appearance.colorSchemePreference }, set: { appearance.colorSchemePreference = $0 })
            ) {
                ForEach(IPadColorSchemePreference.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("leafspan.settings.appearanceMode")

            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "Reading Theme"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                IPadThemeGalleryGrid(
                    columnCount: 2,
                    regularColumnCount: 3,
                    presetIDPrefix: "leafspan.settings.themePreset",
                    communityIDPrefix: "leafspan.settings.communityTheme",
                    includeCommunityThemes: true
                )
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("leafspan.settings.readingTheme")

            Picker(
                String(localized: "Font Style"),
                selection: Binding(get: { appearance.fontStyle }, set: { appearance.fontStyle = $0 })
            ) {
                ForEach(IPadReadingFontStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("leafspan.settings.fontStyle")

            Picker(
                String(localized: "Text Size"),
                selection: Binding(get: { appearance.readingScale }, set: { appearance.readingScale = $0 })
            ) {
                ForEach(IPadReadingScale.allCases) { scale in
                    Text(scale.displayName).tag(scale)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("leafspan.settings.textSize")
        }
    }

    @ViewBuilder
    private var communityThemesSection: some View {
        Section(String(localized: "Community Themes")) {
            Button {
                themeImportMode = .leafspanTheme
                showingThemeImporter = true
            } label: {
                Label(String(localized: "Import Theme…"), systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("leafspan.settings.importTheme")

            Button {
                themeImportMode = .typoraCSS
                showingThemeImporter = true
            } label: {
                Label(String(localized: "Import Typora CSS…"), systemImage: "doc.text.fill")
            }
            .accessibilityIdentifier("leafspan.settings.importTyporaCSS")

            Button {
                do {
                    let starterURL = try appearance.exportStarterThemeTempURL()
                    exportedTemplateShare = IPadShareRequest(items: [starterURL])
                } catch {
                    presentError(appearance.localizedThemeError(error, locale: locale), title: String(localized: "Theme Error"))
                }
            } label: {
                Label(String(localized: "Export Theme Template…"), systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("leafspan.settings.exportStarterTheme")

            if appearance.installedCommunityThemes.isEmpty {
                Text(String(localized: "No imported themes yet. Supports .leafspan-theme and Typora .css files."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(appearance.installedCommunityThemes) { community in
                    communityThemeRow(community)
                }
            }
        }
    }

    @ViewBuilder
    private func communityThemeRow(_ community: LeafspanCommunityTheme) -> some View {
        let isSelected = appearance.activeCommunityTheme?.id == community.id
        Button {
            guard !isSelected else { return }
            appearance.selectCommunityTheme(community)
            showStatus(String(localized: "Applied theme"))
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(IPadThemePreset.pair(community.colors.canvas.light, community.colors.canvas.dark))
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(community.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(community.id)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(appearance.theme.accent)
                        .fontWeight(.semibold)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("leafspan.settings.applyTheme.\(community.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                do {
                    try appearance.deleteCommunityTheme(id: community.id)
                    showStatus(String(localized: "Removed theme"))
                } catch {
                    presentError(appearance.localizedThemeError(error, locale: locale), title: String(localized: "Theme Error"))
                }
            } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
            .accessibilityIdentifier("leafspan.settings.deleteTheme.\(community.id)")
        }
    }

    @ViewBuilder
    private var markdownEditorSection: some View {
        Section(String(localized: "Markdown Editor")) {
            Picker(
                selection: $editorEngineModeRaw
            ) {
                Text(String(localized: "Live Preview (Default)"))
                    .tag(LeafspanMarkdownEditorEngineMode.livePreview.rawValue)
                Text(UIDevice.current.userInterfaceIdiom == .phone
                     ? String(localized: "Classic Source")
                     : String(localized: "Classic Source & Split"))
                    .tag(LeafspanMarkdownEditorEngineMode.classicSource.rawValue)
            } label: {
                settingsIconLabel(String(localized: "Editor Engine"), systemImage: "doc.text.magnifyingglass", tint: .indigo)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("leafspan.settings.editorEngine")
        }
    }

    @ViewBuilder
    private var pdfReadingSection: some View {
        Section(String(localized: "PDF Reading")) {
            Toggle(String(localized: "PDF Dark Comfort"), isOn: $pdfDarkComfort)
                .accessibilityIdentifier("leafspan.settings.pdfDarkComfort")
            Toggle(String(localized: "Auto-enable PDF Dark Mode in Dark Appearance"), isOn: $pdfDarkFollowsAppearance)
                .accessibilityIdentifier("leafspan.settings.pdfDarkFollowsAppearance")
        }
    }

    @ViewBuilder
    private var handwritingSection: some View {
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        Section(isPhone ? String(localized: "Handwriting") : String(localized: "Handwriting & Apple Pencil")) {
            if !isPhone {
                Toggle(String(localized: "Allow Finger Drawing"), isOn: $fingerDrawsPreference)
                    .accessibilityIdentifier("leafspan.settings.fingerDraws")
            }
            Toggle(String(localized: "Pixel Eraser by Default"), isOn: $pixelEraserPreference)
                .accessibilityIdentifier("leafspan.settings.pixelEraser")
            Toggle(String(localized: "Auto-Return After Erasing"), isOn: $eraserAutoReturnPreference)
                .accessibilityIdentifier("leafspan.settings.eraserAutoReturn")
            if !isPhone {
                Toggle(String(localized: "PDF Markup: Apple Pencil Only"), isOn: $pdfInkPencilOnly)
                    .accessibilityIdentifier("leafspan.settings.pdfInkPencilOnly")
            }
        }
    }

    @ViewBuilder
    private var workspaceSection: some View {
        Section(String(localized: "Workspace & Storage")) {
            HStack {
                Text(String(localized: "Current Workspace"))
                Spacer()
                Text(workspace.root?.lastPathComponent ?? String(localized: "None"))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                dismiss()
                Task { @MainActor [platform] in
                    try? await Task.sleep(for: .milliseconds(350))
                    platform.requestWorkspacePicker()
                }
            } label: {
                Label(String(localized: "Switch Workspace…"), systemImage: "folder")
            }
            .accessibilityIdentifier("leafspan.settings.switchWorkspace")

            Button {
                guard !isClearingCache else { return }
                isClearingCache = true
                Task { @MainActor in
                    defer { isClearingCache = false }
                    let reclaimed = await workspace.clearRebuildableCaches()
                    guard !Task.isCancelled else { return }
                    showStatus(IPadSettingsMaintenanceHelper.formattedClearedCacheMessage(reclaimedBytes: reclaimed))
                }
            } label: {
                HStack {
                    Label(String(localized: "Clear Thumbnail Cache"), systemImage: "trash.slash")
                    if isClearingCache {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isClearingCache)
            .accessibilityIdentifier("leafspan.settings.clearThumbnailCache")

            NavigationLink {
                IPadCloudConflictListView()
            } label: {
                HStack {
                    Label(String(localized: "Cloud Conflicts"), systemImage: "exclamationmark.icloud")
                    Spacer()
                    let conflictCount = workspace.unresolvedCloudConflicts.count
                    if conflictCount > 0 {
                        Text("\(conflictCount)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
            }
            .accessibilityIdentifier("leafspan.settings.cloudConflicts")

            NavigationLink {
                IPadRecentlyDeletedView()
            } label: {
                HStack {
                    Label(String(localized: "Recently Deleted"), systemImage: "trash")
                    Spacer()
                    let count = workspace.trashedItemCount
                    if count > 0 {
                        Text("\(count)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("leafspan.settings.recentlyDeleted")
        }
    }

    @ViewBuilder
    private var privacySection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { appLock.isEnabled },
                set: { newValue in
                    Task {
                        let ok = await appLock.setAppLockEnabled(newValue)
                        if !ok, let err = appLock.lastErrorMessage, !err.isEmpty {
                            presentError(err)
                        }
                    }
                }
            )) {
                Label(
                    String(format: String(localized: "App Lock (%@)"), appLock.biometryKind.displayName),
                    systemImage: appLock.biometryKind.systemImage
                )
            }
            .disabled(appLock.isAuthenticating)
            .accessibilityIdentifier("leafspan.settings.appLock")

            if appLock.isEnabled {
                Picker(String(localized: "Require Unlock"), selection: Binding(
                    get: { appLock.autoLockDelay },
                    set: { appLock.setAutoLockDelay($0) }
                )) {
                    ForEach(IPadAppLockAutoLockDelay.allCases) { delay in
                        Text(delay.localizedTitle).tag(delay)
                    }
                }
                .accessibilityIdentifier("leafspan.settings.appLockDelay")
            }

            Toggle(isOn: Binding(
                get: { appLock.privacyBlurEnabled || appLock.isEnabled },
                set: { newValue in
                    appLock.setPrivacyBlurEnabled(newValue)
                }
            )) {
                Label(String(localized: "Hide Content in App Switcher"), systemImage: "eye.slash")
            }
            .disabled(appLock.isEnabled)
            .accessibilityIdentifier("leafspan.settings.privacyBlur")

            Toggle(isOn: Binding(
                get: { spotlight.isIndexingEnabled && !appLock.isEnabled },
                set: { newValue in
                    spotlight.setIndexingEnabled(newValue)
                }
            )) {
                Label(String(localized: "Index Notes in Spotlight"), systemImage: "magnifyingglass")
            }
            .disabled(appLock.isEnabled)
            .accessibilityIdentifier("leafspan.settings.spotlightIndexing")
        } header: {
            Text(String(localized: "Privacy & Lock"))
        } footer: {
            Text(String(localized: "Protects access to the app and individually locked notes. Notes remain standard unlocked files. Locked notes and App Lock automatically pause Spotlight indexing."))
        }
    }

    @ViewBuilder
    private var helpSection: some View {
        Section(String(localized: "Help & Guide")) {
            Button {
                showingFeatureGuide = true
            } label: {
                Label(String(localized: "Feature Guide & What's New"), systemImage: "book.pages")
            }
            .accessibilityIdentifier("leafspan.settings.featureGuide")

            Button {
                Task {
                    await exportLocalDiagnostics()
                }
            } label: {
                Label(String(localized: "Export Local Diagnostics"), systemImage: "doc.text.magnifyingglass")
            }
            .accessibilityIdentifier("leafspan.settings.exportDiagnostics")

            HStack {
                Text(String(localized: "Version"))
                Spacer()
                Text(appVersionLabel)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityIdentifier("leafspan.settings.version")
        }
    }

    @ViewBuilder
    private var proSection: some View {
        Section(String(localized: "Leafspan Pro")) {
            HStack {
                Text(String(localized: "Status"))
                Spacer()
                Text(isProActive ? String(localized: "Pro Active") : String(localized: "Free"))
                    .foregroundStyle(isProActive ? appearance.theme.accent : .secondary)
                    .fontWeight(.medium)
            }

            HStack {
                Text(String(localized: "Plan"))
                Spacer()
                Text(String(localized: "One-time purchase · No subscription"))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            if !purchases.isLocalQA {
                Button {
                    Task {
                        await purchases.restore()
                        guard !Task.isCancelled else { return }
                        showStatus(purchases.localizedMessage(language: studyLanguage) ?? String(localized: "Checked purchases"))
                    }
                } label: {
                    Label(String(localized: "Restore Purchases"), systemImage: "arrow.clockwise")
                }
                .disabled(purchases.busy)
                .accessibilityIdentifier("leafspan.settings.restorePurchases")
            }
        }
    }

    private func settingsIconLabel(_ title: String, systemImage: String, tint: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private var appVersionLabel: String {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? "1.6"
        let build = (info?["CFBundleVersion"] as? String) ?? "1"
        return "\(short) (\(build))"
    }

    private func exportLocalDiagnostics() async {
        let platformName = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let expectedRoot = workspace.root?.standardizedFileURL
        let roots = expectedRoot.map { [$0] } ?? []
        if workspace.storageInventory == nil {
            await workspace.refreshStorageInventory()
        }
        guard !Task.isCancelled, LeafspanWorkspacePathUtilities.isSamePath(workspace.root, expectedRoot) else { return }
        let snapshot = workspace.storageInventory ?? LeafspanStorageInventorySnapshot(
            canonicalDocumentsBytes: 0,
            canonicalDocumentCount: 0,
            indexBytes: 0,
            cacheBytes: 0,
            historyBytes: 0,
            tempFilesBytes: 0
        )
        let report = LeafspanLocalDiagnosticsReport(
            platform: platformName,
            workspaceRoots: roots,
            inventory: snapshot,
            status: workspace.maintenanceStatus
        )
        let lines = [
            "Leafspan Diagnostics (\(platformName))",
            "App Version: \(appVersionLabel)",
            "OS: \(osVersion)",
            "Locale: \(locale.identifier)",
            "Pro Active: \(isProActive)",
            "Workspaces: \(report.workspaceCount)",
            "Unresolved Conflicts: \(workspace.unresolvedCloudConflicts.count)",
            "Recently Deleted Items: \(workspace.trashedItemCount)",
            "Spotlight Enabled: \(spotlight.isIndexingEnabled && !appLock.isEnabled)",
            "Spotlight Pending Clear: \(spotlight.hasPendingIndexClear)",
            "Uploads Content: false",
            "Includes Document Bodies: false",
            "",
            report.formattedSummary(language: studyLanguage)
        ]
        let text = lines.joined(separator: "\n")
        do {
            let url = try IPadSettingsMaintenanceHelper.writeDiagnostics(text)
            guard !Task.isCancelled else { return }
            exportedTemplateShare = IPadShareRequest(items: [url])
        } catch {
            presentError(String(localized: "Diagnostics export failed"))
        }
    }

    private func presentError(_ message: String, title: String = String(localized: "Action Failed")) {
        errorTitle = title
        errorMessage = message
    }

    private func showStatus(_ message: String) {
        withAnimation(.easeInOut(duration: 0.18)) { statusBanner = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeInOut(duration: 0.2)) {
                if statusBanner == message { statusBanner = nil }
            }
        }
    }
}
