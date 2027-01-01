import LeafspanShared
import SwiftUI

enum MacMarkdownExportFormat: String, CaseIterable, Identifiable {
    case pdf
    case html
    case png

    var id: String { rawValue }

    func title(_ language: AppLanguage) -> String {
        switch self {
        case .pdf: MarkdownExportCopy.pdfFormatTitle(language)
        case .html: MarkdownExportCopy.htmlFormatTitle(language)
        case .png: MarkdownExportCopy.pngFormatTitle(language)
        }
    }

    func subtitle(_ language: AppLanguage) -> String {
        switch self {
        case .pdf: MarkdownExportCopy.pdfFormatSubtitle(language)
        case .html: MarkdownExportCopy.htmlFormatSubtitle(language)
        case .png: MarkdownExportCopy.pngFormatSubtitle(language)
        }
    }

    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .html: "globe"
        case .png: "photo.on.rectangle"
        }
    }

    func action(isDark: Bool) -> MacMarkdownExportAction {
        switch self {
        case .pdf: .pdf(isDark: isDark)
        case .html: .html(isDark: isDark)
        case .png: .png(isDark: isDark)
        }
    }
}

enum MacMarkdownExportAction {
    case html(isDark: Bool)
    case pdf(isDark: Bool)
    case png(isDark: Bool)
    case print(isDark: Bool)
}

@MainActor
enum MacMarkdownExportDispatcher {
    static func commandPaletteItem(_ language: AppLanguage) -> LeafspanCommandPaletteItem {
        .init(
            id: .exportCenter,
            title: MarkdownExportCopy.exportCenterMenuTitle(language),
            symbol: "square.and.arrow.up",
            shortcut: "⇧⌘E",
            keywords: ["export", "print", "pdf", "html", "png", "long image", "导出", "打印", "长图", "書き出し", "印刷"]
        )
    }

    static func dispatch(
        action: MacMarkdownExportAction,
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme?,
        language: AppLanguage,
        setMessage: @escaping (String) -> Void
    ) {
        switch action {
        case .html(let isDark):
            if let result = MarkdownDocumentExporter.shared.exportHTML(
                markdown: markdown,
                title: title,
                sourceURL: sourceURL,
                theme: theme,
                isDark: isDark,
                language: language
            ) {
                switch result {
                case .success(let url):
                    setMessage(MarkdownExportCopy.exportedHTML(filename: url.lastPathComponent, language: language))
                case .failure(let error):
                    setMessage(MarkdownExportCopy.htmlExportFailed(message: error.localizedDescription, language: language))
                }
            }
        case .pdf(let isDark):
            MarkdownDocumentExporter.shared.exportPDF(
                markdown: markdown,
                title: title,
                sourceURL: sourceURL,
                theme: theme,
                isDark: isDark,
                language: language,
                onStart: { setMessage(MarkdownExportCopy.exportingPDF(language)) }
            ) { result in
                switch result {
                case .success(let url):
                    setMessage(MarkdownExportCopy.exportedPDF(filename: url.lastPathComponent, language: language))
                case .failure(let error):
                    if !(error is CancellationError) {
                        setMessage(MarkdownExportCopy.pdfExportFailed(message: error.localizedDescription, language: language))
                    }
                }
            }
        case .png(let isDark):
            MarkdownDocumentExporter.shared.exportLongImagePNG(
                markdown: markdown,
                title: title,
                sourceURL: sourceURL,
                theme: theme,
                isDark: isDark,
                language: language,
                onStart: { setMessage(MarkdownExportCopy.exportingPNG(language)) }
            ) { result in
                switch result {
                case .success(let url):
                    setMessage(MarkdownExportCopy.exportedPNG(filename: url.lastPathComponent, language: language))
                case .failure(let error):
                    if !(error is CancellationError) {
                        setMessage(MarkdownExportCopy.pngExportFailed(message: error.localizedDescription, language: language))
                    }
                }
            }
        case .print(let isDark):
            MarkdownDocumentExporter.shared.printMarkdown(
                markdown: markdown,
                title: title,
                sourceURL: sourceURL,
                theme: theme,
                isDark: isDark
            ) { result in
                if case .failure(let error) = result, !(error is CancellationError) {
                    setMessage(MarkdownExportCopy.printFailed(message: error.localizedDescription, language: language))
                }
            }
        }
    }
}

struct MarkdownExportSheet: View {
    let documentTitle: String
    let themeName: String
    let defaultDarkAppearance: Bool
    let language: AppLanguage
    let onExport: (MacMarkdownExportFormat, Bool) -> Void
    let onPrint: (Bool) -> Void
    let onCancel: () -> Void

    @State private var format: MacMarkdownExportFormat = .pdf
    @State private var useDarkAppearance: Bool

    init(
        documentTitle: String,
        themeName: String,
        defaultDarkAppearance: Bool,
        language: AppLanguage,
        onExport: @escaping (MacMarkdownExportFormat, Bool) -> Void,
        onPrint: @escaping (Bool) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.documentTitle = documentTitle
        self.themeName = themeName
        self.defaultDarkAppearance = defaultDarkAppearance
        self.language = language
        self.onExport = onExport
        self.onPrint = onPrint
        self.onCancel = onCancel
        _useDarkAppearance = State(initialValue: defaultDarkAppearance)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(MarkdownExportCopy.exportCenterSheetTitle(language))
                    .font(.title3.weight(.semibold))
                Text(documentTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(MarkdownExportCopy.formatLabel(language))
                    .font(.subheadline.weight(.medium))
                Picker(MarkdownExportCopy.formatLabel(language), selection: $format) {
                    ForEach(MacMarkdownExportFormat.allCases) { item in
                        Label(item.title(language), systemImage: item.symbol).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("pks-markdown-export-format")

                Text(format.subtitle(language))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $useDarkAppearance) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(MarkdownExportCopy.darkAppearanceToggle(language))
                            .font(.subheadline.weight(.medium))
                        Text(MarkdownExportCopy.darkAppearanceHint(language))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityIdentifier("pks-markdown-export-dark-appearance")

                HStack {
                    Text(MarkdownExportCopy.activeThemeLabel(language))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(themeName)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button(MarkdownExportCopy.printActionTitle(language)) {
                    onPrint(useDarkAppearance)
                }
                .accessibilityIdentifier("pks-markdown-export-print")

                Spacer()

                Button(MarkdownExportCopy.cancelActionTitle(language), role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pks-markdown-export-cancel")

                Button(MarkdownExportCopy.exportActionTitle(language)) {
                    onExport(format, useDarkAppearance)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("pks-markdown-export-confirm")
            }
        }
        .padding(20)
        .frame(width: 440)
        .accessibilityIdentifier("pks-markdown-export-sheet")
    }
}
