import SwiftUI
import UniformTypeIdentifiers
import LeafspanShared
import MarkdownUI

/// Native application Settings. Appearance, language and reading style use independent
/// persisted keys so one preference never becomes an authority for another.
struct NotesAppearanceSettings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppAppearance.defaultsKey) private var appearanceID = AppAppearance.system.rawValue
    @AppStorage(AppLanguage.defaultsKey) private var languageID = AppLanguage.system.rawValue
    @AppStorage("PKSNotesReadingTheme") private var themeID = NotesTheme.leafspan.rawValue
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
    private var theme: NotesTheme { NotesTheme.restored(themeID) }

    var body: some View {
        Form {
            Section {
                LabeledContent(language.text("Appearance")) {
                    preferenceChoices(AppAppearance.allCases, selected: appearance, idPrefix: "pks-appearance-choice-") { option in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                            appearanceID = option.rawValue
                        }
                    } label: { option in
                        language.text(option.rawValue.capitalized)
                    } symbol: { option in
                        option.symbol
                    }
                    .frame(maxWidth: 300)
                }

                LabeledContent(language.text("Language")) {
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
                    .frame(maxWidth: 380)
                }
            } header: {
                Text(language.text("General"))
            }

            Section {
                Picker(language.text("List presentation"), selection: $auxiliaryListPresentation) {
                    Text(language.text("Side Pane")).tag("pane")
                    Text(language.text("Large Sheet")).tag("sheet")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("pks-list-presentation-setting")

                Picker(language.text("Editor Engine"), selection: $editorEngineModeRaw) {
                    Text(language.localized(en: "Live Preview (Default)", zh: "所见即所得（默认）", ja: "ライブプレビュー（デフォルト）"))
                        .tag(LeafspanMarkdownEditorEngineMode.livePreview.rawValue)
                    Text(language.localized(en: "Classic Source & Split", zh: "经典源码与分栏", ja: "クラシックソース＆分割"))
                        .tag(LeafspanMarkdownEditorEngineMode.classicSource.rawValue)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("pks-editor-engine-setting")
            } header: {
                Text(language.text("Markdown Editor"))
            } footer: {
                Text(
                    language.localized(
                        en: "Live Preview uses a single Typora-style surface for reading and writing and hides the toolbar Edit / Split / Read bar. Switch to Classic to restore Source & Split views.",
                        zh: "所见即所得直接以 Typora 风格阅读与编辑，并隐藏顶部编辑/分栏/阅读切换栏；切换为经典模式可恢复源码与分栏视图。",
                        ja: "ライブプレビューは Typora スタイルの単一画面で閲覧と編集を行い、ツールバーの編集／分割／閲覧切替を非表示にします。クラシックに切り替えるとソースと分割表示が戻ります。"
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: columns, spacing: 10) {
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
                .padding(.vertical, 2)

                DisclosureGroup(isExpanded: $showClassicThemes) {
                    LazyVGrid(columns: columns, spacing: 10) {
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
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("pks-theme-classic-disclosure")

                Toggle(isOn: $tintsChrome) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(language.localized(
                            en: "Tint window chrome with theme",
                            zh: "界面色调跟随主题",
                            ja: "ウィンドウ外観にもテーマ色を適用"
                        ))
                        Text(language.localized(
                            en: "Off keeps macOS neutral toolbar and sidebar while switching paper, typography, and code colors.",
                            zh: "关闭后顶栏与侧栏保持系统原生中性色调，仅切换纸张、排版与代码配色。",
                            ja: "オフにするとツールバーとサイドバーは標準の中立色を維持し、紙面・組版・コード色のみ切り替わります。"
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("pks-theme-tint-chrome-toggle")

                HStack(spacing: 10) {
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
                            exportCommunityTheme(theme.exportStarterPackage())
                        } label: {
                            Label(language.text("Export Theme Template…"), systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("pks-community-theme-export-template")
                    } label: {
                        Label(
                            language.localized(en: "Manage Themes…", zh: "管理主题…", ja: "テーマを管理…"),
                            systemImage: "slider.horizontal.3"
                        )
                    }
                    .controlSize(.small)
                    .fixedSize()

                    if case .community = theme {
                        Button(language.text("Revert to Default Theme")) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                themeID = NotesTheme.leafspan.rawValue
                            }
                        }
                        .buttonStyle(.link)
                        .controlSize(.small)
                    }

                    Spacer(minLength: 0)

                    if let themeMessage {
                        Text(themeMessage)
                            .foregroundStyle(.secondary)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } header: {
                Text(language.localized(en: "Theme", zh: "主题", ja: "テーマ"))
            }

            Section {
                LabeledContent(language.text("Text Size")) {
                    HStack(spacing: 10) {
                        Slider(value: $fontAdjustment, in: -2...4)
                            .accessibilityIdentifier("pks-typography-size")
                        Text(String(format: "%.1f pt", theme.typography.bodySize + fontAdjustment))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent(language.text("Line Spacing")) {
                    HStack(spacing: 10) {
                        Slider(value: $lineAdjustment, in: -0.15...0.30)
                            .accessibilityIdentifier("pks-typography-leading")
                        Text(String(format: "%d%%", Int((theme.typography.lineSpacing + lineAdjustment) * 100)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                LabeledContent(language.text("Reading Width")) {
                    HStack(spacing: 10) {
                        Slider(value: $widthAdjustment, in: -160...160)
                            .accessibilityIdentifier("pks-typography-width")
                        Text(String(format: "%d pt", Int(theme.typography.pageWidth + widthAdjustment)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                HStack {
                    Spacer()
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
            } header: {
                Text(language.text("Typography"))
            } footer: {
                Text(language.localized(
                    en: "Adjustments apply on top of the active theme.",
                    zh: "以下滑块为基于当前主题默认值的个人微调。",
                    ja: "以下の調整は現在のテーマの初期値に対する微調整です。"
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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
            themeMessage = language.text(error.localizedDescription)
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
            themeMessage = language.text(error.localizedDescription)
        }
    }

    @MainActor
    private func exportCommunityTheme(_ package: CommunityReadingTheme) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = package.id + ".leafspan-theme"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try CommunityThemeStore.application.export(package, to: url)
            themeMessage = nil
        } catch {
            themeMessage = language.text(error.localizedDescription)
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
            themeMessage = language.text(error.localizedDescription)
        }
        removalTarget = nil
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
                    .font(.system(size: candidate.typography.bodySize, design: candidate.typography.design))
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
    private func settingsGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            content()
        }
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
        HStack(spacing: 6) {
            ForEach(options) { option in
                let isSelected = selected == option
                Button {
                    action(option)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: symbol(option))
                            .font(.system(size: 12, weight: .medium))
                        Text(label(option))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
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
    }
}


private struct ThemeSwatchCard: View {
    let option: NotesTheme
    let title: String
    let selected: Bool
    var tintsChrome: Bool = true
    var isImported: Bool = false
    var onPreview: (() -> Void)? = nil
    var onExport: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.notesLanguage) private var language

    var body: some View {
        let syntax = option.syntaxPalette
        let isCenteredHeading = option.heading1Alignment == .center
        let showsUnderline = option.heading1RuleStyle == .underlined || option.heading2RuleStyle == .underlined
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                // Editorial mini preview: toolbar + heading ornament + quote callout + code chip
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Circle().fill(tintsChrome ? option.chromeAccent : Color.secondary.opacity(0.45)).frame(width: 5, height: 5)
                        RoundedRectangle(cornerRadius: 1.5).fill(option.ink.opacity(0.24)).frame(width: 28, height: 3)
                        Spacer()
                        RoundedRectangle(cornerRadius: 1.5).fill((tintsChrome ? option.chromeAccent : Color.secondary).opacity(0.28)).frame(width: 10, height: 3)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 12)
                    .background(option.chromeToolbarSurface(for: colorScheme, tintsChrome: tintsChrome))

                    VStack(alignment: isCenteredHeading ? .center : .leading, spacing: 4) {
                        // Heading line honoring theme.headingColor + alignment + rule style
                        Group {
                            if option.heading2RuleStyle == .accentBar {
                                HStack(spacing: 3.5) {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(option.chromeAccent)
                                        .frame(width: 2.5, height: 6)
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(option.headingColor)
                                        .frame(width: 48, height: 4)
                                }
                            } else if showsUnderline {
                                VStack(alignment: isCenteredHeading ? .center : .leading, spacing: 2) {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(option.headingColor)
                                        .frame(width: 52, height: 4)
                                    Rectangle()
                                        .fill(option.headingRuleColor)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 0.75)
                                }
                            } else {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(option.headingColor)
                                    .frame(width: 48, height: 4)
                            }
                        }

                        // Prose line
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(option.ink.opacity(0.30))
                            .frame(maxWidth: 88, maxHeight: 2.5)
                            .frame(height: 2.5)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        // Tinted blockquote mini-callout
                        HStack(spacing: 3.5) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(option.blockquoteBorderColor)
                                .frame(width: max(1.5, min(3, option.quoteRuleWidth)), height: 7)
                            RoundedRectangle(cornerRadius: 1)
                                .fill(option.ink.opacity(0.28))
                                .frame(width: 44, height: 2.5)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 2.5)
                        .background(option.blockquoteBackground, in: RoundedRectangle(cornerRadius: min(4, option.quoteCornerRadius), style: .continuous))

                        // Code chip + syntax dots
                        HStack(spacing: 3.5) {
                            Circle().fill(syntax.keyword).frame(width: 4.5, height: 4.5)
                            Circle().fill(syntax.string).frame(width: 4.5, height: 4.5)
                            Circle().fill(syntax.type).frame(width: 4.5, height: 4.5)
                            Circle().fill(syntax.function).frame(width: 4.5, height: 4.5)
                            Spacer()
                        }
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 2.5)
                        .background(option.codeBackground, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(option.canvas)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                }

                HStack(spacing: 5) {
                    Image(systemName: option.symbol)
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isImported, let id = option.rawValue.split(separator: ":").last {
                        Menu {
                            if let onPreview {
                                Button(language.text("Preview"), action: onPreview)
                            }
                            if let onExport {
                                Button(language.text("Export Theme…"), action: onExport)
                            }
                            if let onRemove {
                                Divider()
                                Button(language.text("Remove Theme"), role: .destructive, action: onRemove)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 16)
                        .accessibilityLabel(language.text("Theme Actions"))
                        .accessibilityIdentifier("pks-community-theme-actions-" + String(id))
                    }
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .padding(7)
            .background(
                selected
                    ? option.chromeAccent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                    : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        selected ? option.chromeAccent.opacity(0.78) : Color.primary.opacity(0.07),
                        lineWidth: selected ? 1.5 : 0.5
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityRemoveTraits(selected ? [] : .isSelected)
        .accessibilityIdentifier("pks-theme-card-\(option.rawValue)")
    }
}
