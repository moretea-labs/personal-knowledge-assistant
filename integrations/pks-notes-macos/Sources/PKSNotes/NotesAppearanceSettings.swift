import SwiftUI
import UniformTypeIdentifiers
import LeafspanShared
import MarkdownUI

/// Native application Settings. Appearance, language and reading style use independent
/// persisted keys so one preference never becomes an authority for another.
struct NotesAppearanceSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppAppearance.defaultsKey) private var appearanceID = AppAppearance.system.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var languageID = AppLanguage.system.rawValue
    @AppStorage("PKSNotesReadingTheme") private var themeID = NotesTheme.leafspan.rawValue
    @AppStorage(CommunityThemeStore.revisionDefaultsKey) private var communityThemeRevision = 0
    @AppStorage(NotesTheme.tintChromeDefaultsKey) private var tintsChrome = true
    @AppStorage("PKSNotesFontAdjustment") private var fontAdjustment = 0.0
    @AppStorage("PKSNotesLineAdjustment") private var lineAdjustment = 0.0
    @AppStorage("PKSNotesWidthAdjustment") private var widthAdjustment = 0.0
    @AppStorage("LeafspanAuxiliaryListPresentation") private var auxiliaryListPresentation = "pane"
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey) private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue
    @State private var installedThemes: [CommunityReadingTheme] = []
    @State private var previewTheme: NotesTheme?
    @State private var previewImportReport: (mappedRules: [String], skippedRules: [String])?
    @State private var themeMessage: String?
    @State private var removalTarget: CommunityReadingTheme?
    @State private var confirmingRemoval = false
    @State private var showClassicThemes = false

    private var appearance: AppAppearance { AppAppearance.restored(appearanceID) }
    private var language: AppLanguage { AppLanguage.restored(languageID) }
    private var theme: NotesTheme {
        _ = communityThemeRevision
        return NotesTheme.restored(themeID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                paneHeader
                generalCard
                themeCard
                typographyCard
                editorCard
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            installedThemes = CommunityThemeStore.application.installed()
            if NotesTheme.classicCases.contains(theme) {
                showClassicThemes = true
            }
        }
        .sheet(item: $previewTheme) { communityPreview($0) }
        .confirmationDialog(language.text("Remove Theme?"),
                            isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button(language.text("Remove Theme"), role: .destructive) { removeCommunityTheme() }
            Button(language.text("Cancel"), role: .cancel) { removalTarget = nil }
        }
    }

    private var paneHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(language.text("Appearance"))
                .font(.system(size: 18, weight: .semibold))
            Text(language.localized(
                en: "Personalize interface style, reading theme, typography, and editor surface.",
                zh: "自定义界面外观、阅读主题、排版节奏与编辑模式。",
                ja: "外観モード、読書テーマ、組版、エディタ表示を調整できます。"
            ))
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    private var generalCard: some View {
        settingsCard(title: language.text("General")) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Text(language.text("Appearance"))
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 82, alignment: .leading)
                    preferenceChoices(AppAppearance.allCases, selected: appearance, idPrefix: "pks-appearance-choice-") { option in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                            appearanceID = option.rawValue
                        }
                    } label: { option in
                        language.text(option.rawValue.capitalized)
                    } symbol: { option in
                        option.symbol
                    }
                }

                Divider().opacity(0.6)

                HStack(spacing: 12) {
                    Text(language.text("Language"))
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 82, alignment: .leading)
                    preferenceChoices(AppLanguage.allCases, selected: language, idPrefix: "pks-language-choice-") { option in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                            languageID = option.rawValue
                        }
                    } label: { option in
                        switch option {
                        case .system: language.text("System")
                        case .simplifiedChinese: language.text("Simplified Chinese")
                        case .japanese: language.text("Japanese")
                        case .english: language.text("English")
                        }
                    } symbol: { option in
                        switch option {
                        case .system: "globe"
                        case .simplifiedChinese: "character.book.closed"
                        case .japanese: "character.textbox"
                        case .english: "a.circle"
                        }
                    }
                }
            }
        }
    }

    private var themeCard: some View {
        let curatedColumns = Array(repeating: GridItem(.flexible(), spacing: 9), count: 4)
        let classicColumns = Array(repeating: GridItem(.flexible(), spacing: 9), count: 3)

        return settingsCard(
            title: language.localized(en: "Theme", zh: "主题", ja: "テーマ")
        ) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: curatedColumns, spacing: 9) {
                    ForEach(NotesTheme.curatedCases) { option in
                        ThemeSwatchCard(
                            option: option,
                            title: language.text(option.name),
                            selected: theme == option,
                            tintsChrome: tintsChrome
                        ) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                themeID = option.rawValue
                            }
                        }
                    }
                }

                if !installedThemes.isEmpty {
                    LazyVGrid(columns: curatedColumns, spacing: 9) {
                        ForEach(installedThemes) { package in
                            let candidate = NotesTheme.community(package)
                            ThemeSwatchCard(
                                option: candidate,
                                title: package.name,
                                selected: themeID == candidate.rawValue,
                                tintsChrome: tintsChrome,
                                isImported: true,
                                onPreview: { previewTheme = candidate },
                                onExport: { exportCommunityTheme(package) },
                                onRemove: {
                                    removalTarget = package
                                    confirmingRemoval = true
                                }
                            ) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                    themeID = candidate.rawValue
                                }
                            }
                        }
                    }
                }

                DisclosureGroup(isExpanded: $showClassicThemes) {
                    LazyVGrid(columns: classicColumns, spacing: 9) {
                        ForEach(NotesTheme.classicCases) { option in
                            ThemeSwatchCard(
                                option: option,
                                title: language.text(option.name),
                                selected: theme == option,
                                tintsChrome: tintsChrome
                            ) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                    themeID = option.rawValue
                                }
                            }
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text(language.localized(
                        en: "More Classic Themes (\(NotesTheme.classicCases.count))",
                        zh: "更多经典内置主题（\(NotesTheme.classicCases.count)）",
                        ja: "その他のクラシックテーマ（\(NotesTheme.classicCases.count)）"
                    ))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                }
                .accessibilityLabel(language.localized(
                    en: "More Classic Themes (\(NotesTheme.classicCases.count))",
                    zh: "更多经典内置主题（\(NotesTheme.classicCases.count)）",
                    ja: "その他のクラシックテーマ（\(NotesTheme.classicCases.count)）"
                ))
                .accessibilityIdentifier("pks-theme-classic-disclosure")

                Divider().opacity(0.6)

                Toggle(isOn: $tintsChrome) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.localized(
                            en: "Tint window chrome with theme",
                            zh: "界面色调跟随主题",
                            ja: "ウィンドウ外観にもテーマ色を適用"
                        ))
                        .font(.system(size: 12.5, weight: .medium))
                        Text(language.localized(
                            en: "Off keeps macOS neutral toolbar and sidebar while switching paper, typography, and code colors.",
                            zh: "关闭后顶栏与侧栏保持系统原生中性色调，仅切换纸张、排版与代码配色。",
                            ja: "オフにするとツールバーとサイドバーは標準の中立色を維持し、紙面・組版・コード色のみ切り替わります。"
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(language.localized(
                    en: "Tint window chrome with theme",
                    zh: "界面色调跟随主题",
                    ja: "ウィンドウ外観にもテーマ色を適用"
                ))
                .accessibilityIdentifier("pks-theme-tint-chrome-toggle")

                if let themeMessage {
                    Text(themeMessage)
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } trailing: {
            HStack(spacing: 8) {
                if case .community = theme {
                    Button(language.text("Revert to Default Theme")) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                            themeID = NotesTheme.leafspan.rawValue
                        }
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                }

                Menu {
                    Button {
                        importCommunityTheme()
                    } label: {
                        Label(language.text("Import Theme…"), systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("pks-community-theme-import")

                    Button {
                        importTyporaCSSTheme()
                    } label: {
                        Label(
                            language.localized(en: "Import Typora CSS…", zh: "导入 Typora CSS…", ja: "Typora CSS を読み込む…"),
                            systemImage: "doc.text"
                        )
                    }
                    .accessibilityIdentifier("pks-community-theme-import-typora-css")

                    Divider()

                    Button {
                        exportCommunityTheme(theme.exportStarterPackage(), isStarter: true)
                    } label: {
                        Label(language.text("Export Theme Template…"), systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("pks-community-theme-export-template")
                } label: {
                    HStack(spacing: 4) {
                        LeafspanIcon(.slidersHorizontal, size: 12.5, strokeWidth: 1.45)
                        Text(language.localized(en: "Manage Themes…", zh: "管理主题…", ja: "テーマを管理…"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
    }

    private var typographyCard: some View {
        let currentBodySize = theme.typography.bodySize + fontAdjustment
        let currentLinePct = Int((theme.typography.lineSpacing + lineAdjustment) * 100)
        let currentWidth = Int(theme.typography.pageWidth + widthAdjustment)

        return settingsCard(
            title: language.text("Typography")
        ) {
            VStack(alignment: .leading, spacing: 12) {
                typographyLivePreview(bodySize: currentBodySize, lineSpacing: theme.typography.lineSpacing + lineAdjustment, widthPt: CGFloat(currentWidth))

                VStack(spacing: 10) {
                    sliderRow(
                        label: language.text("Text Size"),
                        value: $fontAdjustment,
                        range: -2...4,
                        readout: String(format: "%.1f pt", currentBodySize),
                        identifier: "pks-typography-size"
                    )
                    sliderRow(
                        label: language.text("Line Spacing"),
                        value: $lineAdjustment,
                        range: -0.15...0.30,
                        readout: "\(currentLinePct)%",
                        identifier: "pks-typography-leading"
                    )
                    sliderRow(
                        label: language.text("Reading Width"),
                        value: $widthAdjustment,
                        range: -160...160,
                        readout: "\(currentWidth) pt",
                        identifier: "pks-typography-width"
                    )
                }

                Text(language.localized(
                    en: "Adjustments apply on top of the active theme.",
                    zh: "以下滑块为基于当前主题默认值的个人微调。",
                    ja: "以下の調整は現在のテーマの初期値に対する微調整です。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        } trailing: {
            Button(language.text("Reset Typography")) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    fontAdjustment = 0
                    lineAdjustment = 0
                    widthAdjustment = 0
                }
            }
            .disabled(fontAdjustment == 0 && lineAdjustment == 0 && widthAdjustment == 0)
            .controlSize(.small)
        }
    }

    private func typographyLivePreview(bodySize: Double, lineSpacing: Double, widthPt: CGFloat) -> some View {
        let previewFont = max(12, min(18, bodySize * 0.82))
        let previewWidthRatio = max(0.60, min(1.0, (widthPt - 525) / 380 * 0.4 + 0.6))
        return VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                let innerWidth = geo.size.width * previewWidthRatio
                VStack(alignment: .leading, spacing: 4) {
                    Text(language.localized(
                        en: "Quiet reading rhythm",
                        zh: "舒适的阅读节奏",
                        ja: "心地よい読書リズム"
                    ))
                    .font(theme.resolvedHeadingFont(size: previewFont * 1.18, weight: .semibold))
                    .tracking(theme.headingLetterSpacing * previewFont * 1.18)
                    .foregroundStyle(theme.headingColor)
                    .lineLimit(1)

                    Text(language.localized(
                        en: "Notes remain plain Markdown on disk while typography, line height, and reading width adapt immediately.",
                        zh: "笔记始终以纯 Markdown 文件保存，拖动滑块即可实时预览字号、行距与阅读宽度。",
                        ja: "ノートはプレーンな Markdown のまま、文字サイズ・行間・表示幅をリアルタイムに調整できます。"
                    ))
                    .font(theme.resolvedBodyFont(size: previewFont))
                    .tracking(theme.bodyLetterSpacing * previewFont)
                    .lineSpacing(max(1, previewFont * lineSpacing * 0.65))
                    .foregroundStyle(theme.ink.opacity(0.86))
                    .lineLimit(2)
                }
                .frame(width: innerWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(height: 62)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
    }

    private func sliderRow(
        label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        readout: String,
        identifier: String
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 96, alignment: .leading)
            Slider(value: value, in: range)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
            Text(readout)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
        }
    }

    private var editorCard: some View {
        settingsCard(title: language.text("Markdown Editor")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(language.text("Editor Engine"))
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 96, alignment: .leading)
                    Picker("", selection: $editorEngineModeRaw) {
                        Text(language.localized(en: "Live Preview (Default)", zh: "所见即所得（默认）", ja: "ライブプレビュー（デフォルト）"))
                            .tag(LeafspanMarkdownEditorEngineMode.livePreview.rawValue)
                        Text(language.localized(en: "Classic Source & Split", zh: "经典源码与分栏", ja: "クラシックソース＆分割"))
                            .tag(LeafspanMarkdownEditorEngineMode.classicSource.rawValue)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .accessibilityLabel(language.text("Editor Engine"))
                    .accessibilityIdentifier("pks-editor-engine-setting")
                }

                HStack(spacing: 12) {
                    Text(language.text("List presentation"))
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 96, alignment: .leading)
                    Picker("", selection: $auxiliaryListPresentation) {
                        Text(language.text("Side Pane")).tag("pane")
                        Text(language.text("Large Sheet")).tag("sheet")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 220)
                    .accessibilityLabel(language.text("List presentation"))
                    .accessibilityIdentifier("pks-list-presentation-setting")
                    Spacer(minLength: 0)
                }

                Text(
                    language.localized(
                        en: "Live Preview uses a single Typora-style surface for reading and writing and hides the toolbar Edit / Split / Read bar. Switch to Classic to restore Source & Split views.",
                        zh: "所见即所得直接以 Typora 风格阅读与编辑，并隐藏顶部编辑/分栏/阅读切换栏；切换为经典模式可恢复源码与分栏视图。",
                        ja: "ライブプレビューは Typora スタイルの単一画面で閲覧と編集を行い、ツールバーの編集／分割／閲覧切替を非表示にします。クラシックに切り替えるとソースと分割表示が戻ります。"
                    )
                )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func settingsCard<Content: View, Trailing: View>(
        title: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                trailing()
            }
            content()
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    colorScheme == .dark ? Color.white.opacity(0.04) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.075), lineWidth: 0.5)
                }
        }
    }

    private func settingsCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        settingsCard(title: title, content: content) { EmptyView() }
    }

    @MainActor
    private func importCommunityTheme() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = language.text("Choose a .leafspan-theme file.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let imported = try CommunityThemeStore.application.importFile(url)
            installedThemes = CommunityThemeStore.application.installed()
            themeMessage = nil
            previewImportReport = nil
            previewTheme = .community(imported)
        } catch {
            themeMessage = localizedThemeError(error)
        }
    }

    @MainActor
    private func importTyporaCSSTheme() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var cssTypes: [UTType] = [.plainText]
        if let cssType = UTType(filenameExtension: "css") {
            cssTypes.insert(cssType, at: 0)
        }
        panel.allowedContentTypes = cssTypes
        panel.message = language.localized(
            en: "Choose a Typora .css theme file.",
            zh: "选择一个 Typora .css 主题文件。",
            ja: "Typora の .css テーマファイルを選択してください。"
        )
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let result = try CommunityThemeStore.application.importTyporaCSS(url)
            installedThemes = CommunityThemeStore.application.installed()
            themeMessage = language.localized(
                en: "Imported \(result.theme.name) (\(result.mappedRules.count) rules mapped, \(result.skippedRules.count) skipped).",
                zh: "已导入「\(result.theme.name)」（映射 \(result.mappedRules.count) 条规则，跳过 \(result.skippedRules.count) 条不支持规则）。",
                ja: "「\(result.theme.name)」を読み込みました（\(result.mappedRules.count) 件変換、\(result.skippedRules.count) 件スキップ）。"
            )
            previewImportReport = (result.mappedRules, result.skippedRules)
            previewTheme = .community(result.theme)
        } catch {
            themeMessage = localizedThemeError(error)
        }
    }

    @MainActor
    private func exportCommunityTheme(_ package: CommunityReadingTheme, isStarter: Bool = false) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = package.id + ".leafspan-theme"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            if isStarter {
                try CommunityThemeStore.application.exportStarter(package, to: url)
            } else {
                try CommunityThemeStore.application.export(package, to: url)
            }
            themeMessage = nil
        } catch {
            themeMessage = localizedThemeError(error)
        }
    }

    @MainActor
    private func removeCommunityTheme() {
        guard let package = removalTarget else { return }
        do {
            try CommunityThemeStore.application.delete(id: package.id)
            if themeID == NotesTheme.community(package).rawValue {
                themeID = NotesTheme.leafspan.rawValue
            }
            installedThemes = CommunityThemeStore.application.installed()
            themeMessage = nil
        } catch {
            themeMessage = localizedThemeError(error)
        }
        removalTarget = nil
    }

    private func localizedThemeError(_ error: Error) -> String {
        if let communityError = error as? CommunityThemeError {
            return communityError.localizedDescription(for: language)
        }
        return LeafspanCommunityThemeStore.localizedErrorMessage(for: error, language: language.studyLanguage)
            ?? language.text(error.localizedDescription)
    }

    private func communityPreview(_ candidate: NotesTheme) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(candidate.name).font(.headline)
                Spacer()
                Button(language.text("Close")) {
                    previewImportReport = nil
                    previewTheme = nil
                }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pks-community-theme-preview-close")
            }
            ScrollView {
                Markdown(language.localized(en: """
                # Chapter Notes

                ## Ideas and evidence

                Mark **key concepts** and keep a [reference](https://example.org).

                > Keep an important excerpt with your own interpretation.

                - Summarize the main ideas
                - Review the open questions

                """, zh: """
                # 第一章：课程笔记

                ## 重点与例证

                阅读时可以标记**关键概念**，并保留[参考资料](https://example.org)。

                > 将重要原文和自己的理解放在一起。

                - 整理本章的核心观点
                - 记录需要复习的内容

                """, ja: """
                # 第1章：講義ノート

                ## 要点と例証

                読みながら**重要な概念**をマークし、[参考資料](https://example.org)を残せます。

                > 重要な引用と自分の解釈を並べて記録しましょう。

                - この章の核心となる考えをまとめる
                - 復習が必要な項目を書き留める

                """))
                    .markdownTheme(.pksReading(candidate, fontAdjustment: 0, lineAdjustment: 0))
                    .font(candidate.resolvedBodyFont(size: candidate.typography.bodySize))
                    .tracking(candidate.bodyLetterSpacing * candidate.typography.bodySize)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
            }
            .background(candidate.canvas)
            .frame(height: 350)
            if let report = previewImportReport {
                DisclosureGroup {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if !report.mappedRules.isEmpty {
                                Text(language.localized(
                                    en: "Mapped Rules (\(report.mappedRules.count))",
                                    zh: "已映射规则（\(report.mappedRules.count)）",
                                    ja: "変換されたルール（\(report.mappedRules.count)）"
                                ))
                                .font(.caption.weight(.semibold))
                                ForEach(Array(report.mappedRules.enumerated()), id: \.offset) { _, rule in
                                    Text("• " + rule)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if !report.skippedRules.isEmpty {
                                Text(language.localized(
                                    en: "Skipped Rules (\(report.skippedRules.count))",
                                    zh: "已跳过规则（\(report.skippedRules.count)）",
                                    ja: "スキップされたルール（\(report.skippedRules.count)）"
                                ))
                                .font(.caption.weight(.semibold))
                                .padding(.top, report.mappedRules.isEmpty ? 0 : 4)
                                ForEach(Array(report.skippedRules.enumerated()), id: \.offset) { _, rule in
                                    Text("• " + rule)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }
                    .frame(maxHeight: 110)
                } label: {
                    Text(language.localized(
                        en: "Conversion Report: \(report.mappedRules.count) mapped, \(report.skippedRules.count) skipped",
                        zh: "转换报告：已映射 \(report.mappedRules.count) 条，跳过 \(report.skippedRules.count) 条",
                        ja: "変換レポート：\(report.mappedRules.count) 件変換、\(report.skippedRules.count) 件スキップ"
                    ))
                    .font(.caption.weight(.medium))
                }
                .accessibilityIdentifier("pks-typora-import-report")
            }
            HStack {
                Spacer()
                Button(language.text("Apply Theme")) {
                    themeID = candidate.rawValue
                    previewImportReport = nil
                    previewTheme = nil
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("pks-community-theme-preview-apply")
            }
        }
        .padding(24)
        .frame(width: 590)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pks-community-theme-preview")
    }

    @ViewBuilder
    private func preferenceChoices<Option: Identifiable & Equatable & RawRepresentable>(
        _ options: [Option],
        selected: Option,
        idPrefix: String,
        action: @escaping (Option) -> Void,
        label: @escaping (Option) -> String,
        symbol: @escaping (Option) -> String
    ) -> some View where Option.RawValue == String {
        HStack(spacing: 4) {
            ForEach(options) { option in
                let isSelected = selected == option
                Button {
                    action(option)
                } label: {
                    HStack(spacing: 5) {
                        LeafspanIcon(systemName: symbol(option), size: 12, strokeWidth: 1.45)
                        Text(label(option))
                            .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(selected == option ? Color.accentColor.opacity(0.14) : .clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(option))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityRemoveTraits(isSelected ? [] : .isSelected)
                .accessibilityIdentifier(idPrefix + option.rawValue)
            }
        }
        .padding(3)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.5)
        }
    }
}
