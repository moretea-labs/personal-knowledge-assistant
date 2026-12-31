import SwiftUI

/// Adaptive Markdown formatting and insert toolbar displayed above the macOS editor.
/// Extracted from `NotesWindow` so toolbar presentation and menus stay isolated and testable.
struct MarkdownFormattingToolbarView: View {
    let horizontalInset: CGFloat
    let contentWidth: CGFloat
    let theme: NotesTheme
    let language: AppLanguage
    let model: NotesModel
    let loadedPDFURL: URL?
    let onApplyFormatting: (String) -> Void
    let onChooseImage: () -> Void
    let onPasteImage: () -> Void
    let onInsertMarkdownSnippet: (String) -> Void
    let onOpenInSplitPane: (URL) -> Void

    @Environment(\.colorScheme) private var colorScheme

    nonisolated static func canInsertPDFCitation(
        previewPDF: URL?,
        loadedPDFURL: URL?,
        isLoadingNote: Bool
    ) -> Bool {
        guard !isLoadingNote, let previewPDF, let loadedPDFURL else {
            return false
        }
        return loadedPDFURL.standardizedFileURL == previewPDF.standardizedFileURL
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                commandButton("bold", title: "Bold", symbol: "bold", identifier: "pks-markdown-format-bold")
                commandButton("italic", title: "Italic", symbol: "italic", identifier: "pks-markdown-format-italic")
                commandButton(
                    "code",
                    title: "Inline Code",
                    symbol: "chevron.left.forwardslash.chevron.right",
                    identifier: "pks-markdown-format-code"
                )
                commandButton("link", title: "Link", symbol: "link", identifier: "pks-markdown-format-link")

                Divider()
                    .frame(height: 14)
                    .padding(.horizontal, 4)

                commandButton("bullet", title: "Bullet List", symbol: "list.bullet", identifier: "pks-markdown-format-bullet")
                commandButton("task", title: "Task", symbol: "checklist", identifier: "pks-markdown-format-task")
                commandButton("quote", title: "Quote", symbol: "text.quote", identifier: "pks-markdown-format-quote")

                Divider()
                    .frame(height: 14)
                    .padding(.horizontal, 4)

                formatMenu
                insertMenu
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                commandButton("bold", title: "Bold", symbol: "bold", identifier: "pks-markdown-format-bold")
                commandButton("italic", title: "Italic", symbol: "italic", identifier: "pks-markdown-format-italic")
                formatMenu
                insertMenu
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: contentWidth, alignment: .leading)
        .padding(.horizontal, horizontalInset)
        .frame(maxWidth: .infinity, alignment: .center)
        .buttonStyle(.plain)
        .controlSize(.small)
        .frame(height: NotesGeometry.markdownFormattingToolbarHeight)
        .background(theme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                .frame(height: 0.5)
        }
        .accessibilityIdentifier("pks-markdown-formatting-toolbar")
    }

    private var formatMenu: some View {
        Menu {
            Section(language.text("Heading")) {
                Button(language.text("Heading 1")) { onApplyFormatting("h1") }
                Button(language.text("Heading 2")) { onApplyFormatting("h2") }
                Button(language.text("Heading 3")) { onApplyFormatting("h3") }
            }
            Section(language.text("List")) {
                Button(language.text("Bullet List")) { onApplyFormatting("bullet") }
                Button(language.text("Numbered List")) { onApplyFormatting("ordered") }
                Button(language.text("Task")) { onApplyFormatting("task") }
            }
            Divider()
            Button(language.text("Quote")) { onApplyFormatting("quote") }
            Button(language.text("Link")) { onApplyFormatting("link") }
            Button(language.text("Inline Code")) { onApplyFormatting("code") }
            Button(language.text("Code Block")) { onApplyFormatting("codeBlock") }
        } label: {
            LeafspanHoverContainer { isHovered in
                HStack(spacing: 4) {
                    toolbarSymbol("textformat")
                    Text(language.text("Format"))
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(LeafspanSemanticTokens.controlForeground(active: false, hovered: isHovered))
                .padding(.trailing, 6)
                .background(
                    isHovered ? LeafspanSemanticTokens.controlHoverFill(for: colorScheme) : .clear,
                    in: RoundedRectangle(
                        cornerRadius: LeafspanRawTokens.Radius.smallControl,
                        style: .continuous
                    )
                )
                .contentShape(
                    RoundedRectangle(
                        cornerRadius: LeafspanRawTokens.Radius.smallControl,
                        style: .continuous
                    )
                )
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(language.text("Format"))
        .accessibilityLabel(language.text("Format"))
        .accessibilityIdentifier("pks-markdown-format-compact")
    }

    private var insertMenu: some View {
        Menu {
            Button(language.text("Insert Table"), systemImage: "tablecells") { onApplyFormatting("table") }
            Button(language.text("Choose Image…"), systemImage: "photo.on.rectangle") { onChooseImage() }
            Button(language.text("Paste Image from Clipboard"), systemImage: "photo") { onPasteImage() }
            FlowchartAndLinkageInsertMenuSection(
                model: model,
                language: language,
                onInsertMarkdown: onInsertMarkdownSnippet,
                onOpenInSplitPane: onOpenInSplitPane
            )
            pdfCitationInsertMenuSection
        } label: {
            LeafspanHoverContainer { isHovered in
                toolbarSymbol("plus")
                    .modifier(LeafspanChromeIconLabel(
                        hovered: isHovered,
                        target: NotesGeometry.markdownFormattingToolbarTarget,
                        cornerRadius: LeafspanRawTokens.Radius.smallControl
                    ))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(language.text("Insert"))
        .accessibilityLabel(language.text("Insert"))
        .accessibilityIdentifier("pks-markdown-format-insert")
    }

    @ViewBuilder
    private var pdfCitationInsertMenuSection: some View {
        if let pdf = model.previewPDF {
            Divider()
            Button(language.text("Insert PDF Citation at Cursor"), systemImage: "text.quote") {
                NotificationCenter.default.post(name: NotesMenuEvent.insertPDFCitationAtCursor, object: nil)
            }
            .disabled(!Self.canInsertPDFCitation(
                previewPDF: pdf,
                loadedPDFURL: loadedPDFURL,
                isLoadingNote: model.loadingNote
            ))
            .accessibilityIdentifier("pks-markdown-insert-pdf-citation")
        }
    }

    private func commandButton(
        _ command: String,
        title: String,
        symbol: String,
        identifier: String
    ) -> some View {
        MarkdownToolbarCommandButton(
            title: language.text(title),
            symbol: symbol,
            identifier: identifier
        ) {
            onApplyFormatting(command)
        }
    }

    private func toolbarSymbol(_ name: String) -> some View {
        LeafspanIcon(systemName: name, size: NotesGeometry.markdownFormattingSymbolSize, strokeWidth: 1.5)
            .frame(width: NotesGeometry.markdownFormattingToolbarTarget, height: NotesGeometry.markdownFormattingToolbarTarget)
            .contentShape(Rectangle())
    }
}
