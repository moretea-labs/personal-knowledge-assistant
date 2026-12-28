import AppKit
import LeafspanShared
import SwiftUI

struct PDFQuickNoteDraft: Equatable {
    let page: Int
    let quote: String
    let anchor: PDFSourceAnchor?
}

@MainActor
enum PDFSelectionFloatingBarActions {
    static func nonEmptyQuote(from selectedText: String?) -> String? {
        guard let quote = selectedText,
              !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return quote
    }

    @discardableResult
    static func addQuickHighlight(
        selectedText: String?,
        anchor: PDFSourceAnchor?,
        fallbackPage: Int,
        color: PDFHighlightColor,
        onAddHighlight: (Int, String, String, PDFHighlightColor, PDFSourceAnchor?) -> Void,
        clearSelection: () -> Void
    ) -> Bool {
        guard let quote = nonEmptyQuote(from: selectedText) else { return false }
        let page = anchor?.page ?? fallbackPage
        onAddHighlight(page, quote, "", color, anchor)
        clearSelection()
        return true
    }

    static func makeQuickNoteDraft(
        selectedText: String?,
        anchor: PDFSourceAnchor?,
        fallbackPage: Int
    ) -> PDFQuickNoteDraft? {
        guard let quote = nonEmptyQuote(from: selectedText) else { return nil }
        return PDFQuickNoteDraft(
            page: anchor?.page ?? fallbackPage,
            quote: quote,
            anchor: anchor
        )
    }

    static func addToNote(
        selectedText: String?,
        anchor: PDFSourceAnchor?,
        fallbackPage: Int,
        onQuoteToCurrentNote: ((Int, String?, PDFSourceAnchor?) -> Void)?,
        onAddPageToNote: (Int, String?, PDFSourceAnchor?) -> Void
    ) {
        let page = anchor?.page ?? fallbackPage
        if let onQuoteToCurrentNote {
            onQuoteToCurrentNote(page, selectedText, anchor)
        } else {
            onAddPageToNote(page, selectedText, anchor)
        }
    }

    static func highlightLabel(for color: PDFHighlightColor, language: AppLanguage) -> String {
        switch language.resolved {
        case .simplifiedChinese:
            return "高亮（\(color.label(chinese: true))）"
        case .japanese:
            let jaColor: String
            switch color {
            case .yellow: jaColor = "イエロー"
            case .green: jaColor = "グリーン"
            case .blue: jaColor = "ブルー"
            case .pink: jaColor = "ピンク"
            }
            return "ハイライト（\(jaColor)）"
        case .english, .system:
            return "Highlight (\(color.label(chinese: false)))"
        }
    }

    static func localizedText(en: String, zh: String, ja: String, language: AppLanguage) -> String {
        switch language.resolved {
        case .simplifiedChinese: return zh
        case .japanese: return ja
        case .english, .system: return en
        }
    }
}

struct PDFSelectionFloatingBarView: View {
    let language: AppLanguage
    let url: URL
    let root: URL
    @ObservedObject var controller: PDFReaderController
    let onAddPageToNote: (Int, String?, PDFSourceAnchor?) -> Void
    let onQuoteToCurrentNote: ((Int, String?, PDFSourceAnchor?) -> Void)?
    let onAddHighlight: ((Int, String, String, PDFHighlightColor, PDFSourceAnchor?) -> Void)?
    @Binding var showingQuickNotePopover: Bool

    @State private var copiedSelectionQuote = false
    @State private var quickNoteText = ""
    @State private var quickNoteColor: PDFHighlightColor = .yellow
    @State private var quickNoteDraft: PDFQuickNoteDraft?

    var body: some View {
        HStack(spacing: 4) {
            if let onAddHighlight {
                highlightControls(onAddHighlight: onAddHighlight)
                Divider()
                    .frame(height: 14)
                    .opacity(0.35)
            }
            dragCitationGrip
            Divider()
                .frame(height: 14)
                .opacity(0.35)
            addToNoteButton
            copyQuoteButton
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 4)
        .accessibilityIdentifier("pks-pdf-selection-floating-bar")
        .onChange(of: showingQuickNotePopover) { _, isPresented in
            if !isPresented {
                quickNoteDraft = nil
            }
        }
    }

    private func highlightControls(
        onAddHighlight: @escaping (Int, String, String, PDFHighlightColor, PDFSourceAnchor?) -> Void
    ) -> some View {
        HStack(spacing: 5) {
            ForEach(PDFHighlightColor.allCases) { color in
                let label = PDFSelectionFloatingBarActions.highlightLabel(for: color, language: language)
                Button {
                    let anchor = controller.selectedSourceAnchor()
                    PDFSelectionFloatingBarActions.addQuickHighlight(
                        selectedText: controller.selectedText(),
                        anchor: anchor,
                        fallbackPage: controller.referencePageForCurrentSelection(),
                        color: color,
                        onAddHighlight: onAddHighlight,
                        clearSelection: { controller.clearCurrentSelection() }
                    )
                } label: {
                    Circle()
                        .fill(color.swiftUIColor)
                        .frame(width: 14, height: 14)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
                        }
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(label)
                .accessibilityLabel(label)
            }

            Button {
                let anchor = controller.selectedSourceAnchor()
                guard let draft = PDFSelectionFloatingBarActions.makeQuickNoteDraft(
                    selectedText: controller.selectedText(),
                    anchor: anchor,
                    fallbackPage: controller.referencePageForCurrentSelection()
                ) else { return }
                quickNoteDraft = draft
                quickNoteText = ""
                showingQuickNotePopover = true
            } label: {
                Image(systemName: "text.bubble")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(localized("Highlight with note", zh: "高亮并添加批注", ja: "ハイライトとメモを追加"))
            .accessibilityLabel(localized("Highlight with note", zh: "高亮并添加批注", ja: "ハイライトとメモを追加"))
            .popover(isPresented: $showingQuickNotePopover, arrowEdge: .top) {
                PDFQuickNotePopoverView(
                    language: language,
                    draft: quickNoteDraft,
                    noteText: $quickNoteText,
                    color: $quickNoteColor,
                    onCancel: {
                        quickNoteDraft = nil
                        showingQuickNotePopover = false
                    },
                    onSave: {
                        if let draft = quickNoteDraft {
                            onAddHighlight(draft.page, draft.quote, quickNoteText, quickNoteColor, draft.anchor)
                            controller.clearCurrentSelection()
                        }
                        quickNoteDraft = nil
                        showingQuickNotePopover = false
                    }
                )
            }
        }
        .padding(.leading, 4)
    }

    private var dragCitationGrip: some View {
        HStack(spacing: 5) {
            Image(systemName: "hand.draw")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 11.5, weight: .regular))
            Text(localized("Drag to Note", zh: "拖入笔记", ja: "ノートへドラッグ"))
                .font(.system(size: 11.5, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .contentShape(Capsule())
        .onDrag {
            let citation = controller.selectedCitationForDrag(pdf: url, root: root)
                ?? controller.selectedText() ?? ""
            let provider = NSItemProvider()
            provider.registerDataRepresentation(
                forTypeIdentifier: PDFCitationPasteboard.type.rawValue,
                visibility: .all
            ) { completion in
                completion(citation.data(using: .utf8), nil)
                return nil
            }
            provider.registerObject(citation as NSString, visibility: .all)
            return provider
        }
        .help(localized(
            "Drag into the study note or mind map node to insert quote",
            zh: "拖到右侧笔记或导图节点中直接插入引用",
            ja: "ノートまたはマインドマップのノードにドラッグして引用を挿入"
        ))
    }

    private var addToNoteButton: some View {
        Button {
            PDFSelectionFloatingBarActions.addToNote(
                selectedText: controller.selectedText(),
                anchor: controller.selectedSourceAnchor(),
                fallbackPage: controller.referencePageForCurrentSelection(),
                onQuoteToCurrentNote: onQuoteToCurrentNote,
                onAddPageToNote: onAddPageToNote
            )
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "plus.bubble")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 11.5, weight: .regular))
                Text(onQuoteToCurrentNote != nil
                     ? language.text("Add to Note")
                     : "\(language.text("Add to Study Note"))…")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pks-pdf-selection-add-to-note")
    }

    private var copyQuoteButton: some View {
        Button {
            if let citation = controller.selectedCitationForDrag(pdf: url, root: root) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(citation, forType: .string)
                copiedSelectionQuote = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1200))
                    copiedSelectionQuote = false
                }
            }
        } label: {
            Image(systemName: copiedSelectionQuote ? "checkmark" : "doc.on.doc")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(copiedSelectionQuote ? Color.accentColor : Color.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(language.text("Copy Quote with Source"))
        .accessibilityLabel(language.text("Copy Quote with Source"))
    }

    private func localized(_ en: String, zh: String, ja: String) -> String {
        PDFSelectionFloatingBarActions.localizedText(en: en, zh: zh, ja: ja, language: language)
    }
}

private struct PDFQuickNotePopoverView: View {
    let language: AppLanguage
    let draft: PDFQuickNoteDraft?
    @Binding var noteText: String
    @Binding var color: PDFHighlightColor
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            if let quote = draft?.quote, !quote.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(color.swiftUIColor)
                        .frame(width: 2.5)
                    Text(quote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            TextField(notePlaceholder, text: $noteText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .lineLimit(2...5)
                .padding(8)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button(language.text("Cancel"), action: onCancel)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button(language.text("Save"), action: onSave)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(14)
        .frame(width: 296)
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(titleText)
                .font(.system(size: 12.5, weight: .semibold))
            if let page = draft?.page {
                Text("p.\(page)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            Spacer()
            ForEach(PDFHighlightColor.allCases) { swatch in
                Button {
                    color = swatch
                } label: {
                    Circle()
                        .fill(swatch.swiftUIColor)
                        .frame(width: 13, height: 13)
                        .overlay {
                            if color == swatch {
                                Circle()
                                    .strokeBorder(Color.primary, lineWidth: 1.5)
                                    .padding(-2)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(swatch.label(chinese: language.resolved == .simplifiedChinese))
            }
        }
    }

    private var titleText: String {
        switch language.resolved {
        case .simplifiedChinese: return "添加批注"
        case .japanese: return "メモを追加"
        case .english, .system: return "Add Note"
        }
    }

    private var notePlaceholder: String {
        switch language.resolved {
        case .simplifiedChinese: return "写下你的批注…"
        case .japanese: return "メモを入力…"
        case .english, .system: return "Write your note…"
        }
    }
}
