import AppKit
import LeafspanShared
import SwiftUI

/// Subclassed NSTextView for Typora-style live Markdown editing:
/// - In-place checkbox click toggling (`- [ ]` <-> `- [x]`)
/// - Smart Return/Tab list continuation via `MarkdownSmartEditing`
/// - Preserves native UndoManager & IME (`hasMarkedText()`)
final class LiveMarkdownNSTextView: NSTextView {
    var onCheckboxToggled: ((MarkdownEditResult) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)?

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawCodeBlockCards(in: rect)
    }

    private func drawCodeBlockCards(in rect: NSRect) {
        guard let textStorage, let layoutManager, let textContainer, textStorage.length > 0 else { return }
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let origin = textContainerOrigin
        let padding = textContainer.lineFragmentPadding
        let cardWidth = max(0, textContainer.containerSize.width - padding * 2)
        guard cardWidth > 0 else { return }

        textStorage.enumerateAttribute(.leafspanCodeBlockBackground, in: fullRange, options: []) { value, attrRange, _ in
            guard let fillColor = value as? NSColor, attrRange.length > 0 else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: attrRange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            let bounding = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            guard bounding.height > 0 else { return }
            let cardRect = NSRect(
                x: origin.x + padding,
                y: origin.y + bounding.minY - 4,
                width: cardWidth,
                height: bounding.height + 8
            )
            guard cardRect.intersects(rect) else { return }
            let path = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
            fillColor.setFill()
            path.fill()
            let strokeColor = fillColor.blended(withFraction: 0.12, of: .labelColor) ?? fillColor
            strokeColor.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 0.5
            path.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if !hasMarkedText(),
           let layoutManager,
           let textContainer {
            let viewPoint = convert(event.locationInWindow, from: nil)
            let containerPoint = NSPoint(
                x: viewPoint.x - textContainerOrigin.x,
                y: viewPoint.y - textContainerOrigin.y
            )
            var fraction: CGFloat = 0
            let charIndex = layoutManager.characterIndex(
                for: containerPoint,
                in: textContainer,
                fractionOfDistanceBetweenInsertionPoints: &fraction
            )
            if charIndex < (string as NSString).length,
               let toggled = LeafspanLiveMarkdownEngine.togglingCheckbox(in: string, atUTF16Index: charIndex) {
                applyProgrammaticEdit(toggled)
                onCheckboxToggled?(toggled)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        if !hasMarkedText() {
            if selector == #selector(insertNewline(_:)),
               let result = MarkdownSmartEditing.continueLineOnReturn(in: string, selection: selectedRange()) {
                applyProgrammaticEdit(result)
                return
            }
            if selector == #selector(insertTab(_:)),
               let result = MarkdownSmartEditing.indentListLines(in: string, selection: selectedRange(), outdent: false) {
                applyProgrammaticEdit(result)
                return
            }
            if selector == #selector(insertBacktab(_:)),
               let result = MarkdownSmartEditing.indentListLines(in: string, selection: selectedRange(), outdent: true) {
                applyProgrammaticEdit(result)
                return
            }
        }
        super.doCommand(by: selector)
    }

    override func paste(_ sender: Any?) {
        if !hasMarkedText(),
           case .plainText(let pasted) = MarkdownPasteboardHelper.classify(.general),
           !pasted.isEmpty {
            let result = MarkdownSmartEditing.smartPaste(pasted, into: string, selection: selectedRange())
            applyProgrammaticEdit(result)
            return
        }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if !hasMarkedText(),
           let pasted = NSPasteboard.general.string(forType: .string),
           !pasted.isEmpty {
            let current = string as NSString
            let sel = selectedRange()
            let safeRange = NSRange(
                location: min(sel.location, current.length),
                length: min(sel.length, max(0, current.length - min(sel.location, current.length)))
            )
            if shouldChangeText(in: safeRange, replacementString: pasted) {
                textStorage?.replaceCharacters(in: safeRange, with: pasted)
                didChangeText()
                let nextLoc = min(safeRange.location + (pasted as NSString).length, (string as NSString).length)
                setSelectedRange(NSRange(location: nextLoc, length: 0))
                return
            }
        }
        super.pasteAsPlainText(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if resolvedDroppedMarkdown(from: sender) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if resolvedDroppedMarkdown(from: sender) != nil {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let markdown = resolvedDroppedMarkdown(from: sender) {
            let viewPoint = convert(sender.draggingLocation, from: nil)
            let dropIndex = characterIndexForInsertion(at: viewPoint)
            let safeLoc = min(max(0, dropIndex), (string as NSString).length)
            let range = NSRange(location: safeLoc, length: 0)
            if shouldChangeText(in: range, replacementString: markdown) {
                textStorage?.replaceCharacters(in: range, with: markdown)
                didChangeText()
                setSelectedRange(NSRange(location: safeLoc + (markdown as NSString).length, length: 0))
                return true
            }
        }
        return super.performDragOperation(sender)
    }

    private func resolvedDroppedMarkdown(from sender: NSDraggingInfo) -> String? {
        guard let resolver = onResolveDroppedFileURLs,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return nil
        }
        return resolver(urls)
    }

    func applyExternalTextPreservingUndo(_ newText: String, selection: NSRange) {
        let oldNS = string as NSString
        let newNS = newText as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length
        if oldLen == 0 {
            string = newText
            let safeLoc = min(max(0, selection.location), newLen)
            let safeLen = min(max(0, selection.length), newLen - safeLoc)
            setSelectedRange(NSRange(location: safeLoc, length: safeLen))
            return
        }
        var prefix = 0
        let minLen = min(oldLen, newLen)
        while prefix < minLen && oldNS.character(at: prefix) == newNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < (minLen - prefix) &&
            oldNS.character(at: oldLen - 1 - suffix) == newNS.character(at: newLen - 1 - suffix) {
            suffix += 1
        }
        let replaceRange = NSRange(location: prefix, length: oldLen - prefix - suffix)
        let replacement = newNS.substring(with: NSRange(location: prefix, length: newLen - prefix - suffix))
        if shouldChangeText(in: replaceRange, replacementString: replacement) {
            textStorage?.replaceCharacters(in: replaceRange, with: replacement)
            didChangeText()
            let updatedLen = (string as NSString).length
            let safeLoc = min(max(0, selection.location), updatedLen)
            let safeLen = min(max(0, selection.length), updatedLen - safeLoc)
            setSelectedRange(NSRange(location: safeLoc, length: safeLen))
        }
    }

    private func applyProgrammaticEdit(_ result: MarkdownEditResult) {
        let oldNS = string as NSString
        let newNS = result.text as NSString
        let oldLen = oldNS.length
        let newLen = newNS.length

        var prefix = 0
        let minLen = min(oldLen, newLen)
        while prefix < minLen && oldNS.character(at: prefix) == newNS.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < (minLen - prefix) &&
            oldNS.character(at: oldLen - 1 - suffix) == newNS.character(at: newLen - 1 - suffix) {
            suffix += 1
        }

        let replaceRange = NSRange(location: prefix, length: oldLen - prefix - suffix)
        let replacement = newNS.substring(with: NSRange(location: prefix, length: newLen - prefix - suffix))
        if shouldChangeText(in: replaceRange, replacementString: replacement) {
            textStorage?.replaceCharacters(in: replaceRange, with: replacement)
            didChangeText()
            let updatedLen = (string as NSString).length
            let safeLoc = min(max(0, result.selection.location), updatedLen)
            let safeLen = min(max(0, result.selection.length), updatedLen - safeLoc)
            setSelectedRange(NSRange(location: safeLoc, length: safeLen))
        }
    }
}

struct LiveMarkdownTextEditor: View {
    @Binding var text: String
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let onOpenTags: (() -> Void)?
    let onOpenLink: ((URL) -> Bool)?
    let onConfigureTextView: ((NSTextView, NSScrollView) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil

    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var requestedFocusRange: NSRange?

    private var frontmatter: LeafspanLiveFrontmatterSummary? {
        LeafspanLiveMarkdownEngine.extractFrontmatter(in: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let frontmatter {
                LiveMarkdownTagCapsuleBar(
                    frontmatter: frontmatter,
                    accentColor: theme.linkColor,
                    inkColor: theme.ink,
                    surfaceColor: theme.codeBackground,
                    onTap: onOpenTags
                )
            }
            LiveMarkdownNSTextViewRepresentable(
                text: $text,
                selectionRange: $selectionRange,
                requestedFocusRange: $requestedFocusRange,
                theme: theme,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                onOpenLink: onOpenLink,
                onConfigureTextView: onConfigureTextView,
                onResolveDroppedFileURLs: onResolveDroppedFileURLs
            )
            LiveMarkdownRichBlockTray(
                text: $text,
                selection: selectionRange,
                theme: theme,
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL,
                onFocusRange: { range in
                    requestedFocusRange = NSRange(location: range.location, length: 0)
                }
            )
        }
    }
}

private struct LiveMarkdownTagCapsuleBar: View {
    let frontmatter: LeafspanLiveFrontmatterSummary
    let accentColor: Color
    let inkColor: Color
    let surfaceColor: Color
    let onTap: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    onTap?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "tag")
                            .font(.system(size: 10.5, weight: .semibold))
                        if frontmatter.tags.isEmpty {
                            Text("\(AppLanguage.current.text("Properties")) (\(frontmatter.propertyCount))")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accentColor.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(onTap == nil)

                ForEach(frontmatter.tags, id: \.self) { tag in
                    Button {
                        onTap?()
                    } label: {
                        Text("#\(tag)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(inkColor.opacity(0.82))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(surfaceColor))
                    }
                    .buttonStyle(.plain)
                    .disabled(onTap == nil)
                }
            }
            .padding(.bottom, 8)
        }
    }
}

private struct LiveMarkdownNSTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var selectionRange: NSRange
    @Binding var requestedFocusRange: NSRange?
    let theme: NotesTheme
    let fontSize: CGFloat
    let lineSpacing: CGFloat
    let onOpenLink: ((URL) -> Bool)?
    let onConfigureTextView: ((NSTextView, NSScrollView) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = LiveMarkdownNSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.insertionPointColor = NSColor(theme.linkColor)

        textView.registerForDraggedTypes([.fileURL, .string])
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs
        textView.onCheckboxToggled = { [weak coordinator = context.coordinator] result in
            coordinator?.parent.text = result.text
            coordinator?.restyle(textView)
        }

        textView.string = text
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.applyInitialStyling(textView)
        onConfigureTextView?(textView, scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? LiveMarkdownNSTextView else { return }
        textView.insertionPointColor = NSColor(theme.linkColor)
        textView.onResolveDroppedFileURLs = onResolveDroppedFileURLs

        if !textView.hasMarkedText() && textView.string != text {
            let savedSelection = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            textView.applyExternalTextPreservingUndo(text, selection: savedSelection)
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.restyle(textView)
        } else if !textView.hasMarkedText() {
            context.coordinator.restyleIfThemeChanged(textView)
        }

        if let focusRange = requestedFocusRange {
            let maxLen = (textView.string as NSString).length
            let safeLoc = min(max(0, focusRange.location), maxLen)
            let safeLen = min(max(0, focusRange.length), maxLen - safeLoc)
            let clamped = NSRange(location: safeLoc, length: safeLen)
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
            context.coordinator.restyle(textView)
            DispatchQueue.main.async {
                selectionRange = clamped
                requestedFocusRange = nil
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LiveMarkdownNSTextViewRepresentable
        weak var textView: LiveMarkdownNSTextView?
        var isProgrammaticUpdate = false
        private var lastThemeSignature: String = ""
        private var lastStyledTextHash: Int = 0
        private var lastStyledLength: Int = -1
        private var lastStyledActiveBounds: LeafspanLiveActiveLineBounds?

        init(parent: LiveMarkdownNSTextViewRepresentable) {
            self.parent = parent
        }

        func applyInitialStyling(_ textView: LiveMarkdownNSTextView) {
            restyle(textView)
            lastThemeSignature = themeSignature()
        }

        func restyleIfThemeChanged(_ textView: LiveMarkdownNSTextView) {
            let sig = themeSignature()
            if sig != lastThemeSignature {
                lastThemeSignature = sig
                restyle(textView)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else {
                return
            }
            let updated = tv.string
            if parent.text != updated {
                parent.text = updated
            }
            restyle(tv)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isProgrammaticUpdate,
                  let tv = notification.object as? LiveMarkdownNSTextView else { return }
            guard !LeafspanLiveMarkdownEngine.shouldDeferStyling(hasMarkedText: tv.hasMarkedText()) else {
                return
            }
            let sel = tv.selectedRange()
            if parent.selectionRange != sel {
                DispatchQueue.main.async {
                    self.parent.selectionRange = sel
                }
            }
            restyleIfNeeded(tv)
            SlashCommandPopoverController.shared.revalidateCaret(in: tv)
            WikiLinkPopoverController.shared.revalidateCaret(in: tv)
        }

        func textDidEndEditing(_ notification: Notification) {
            SlashCommandPopoverController.shared.dismiss()
            WikiLinkPopoverController.shared.dismiss()
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL, let handler = parent.onOpenLink {
                if url.scheme == LeafspanWikiLinkCodec.scheme,
                   let relativeURL = LeafspanWikiLinkCodec.relativeURL(fromWikiLink: url) {
                    return handler(relativeURL)
                }
                return handler(url)
            }
            return false
        }

        func restyleIfNeeded(_ textView: NSTextView) {
            let currentText = textView.string
            let textHash = currentText.hashValue
            let textLen = (currentText as NSString).length
            let activeBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: textView.selectedRange())
            let sig = themeSignature()
            if textHash == lastStyledTextHash,
               textLen == lastStyledLength,
               activeBounds == lastStyledActiveBounds,
               sig == lastThemeSignature {
                return
            }
            restyle(textView)
        }

        func restyle(_ textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let savedSelection = textView.selectedRange()
            let currentText = textView.string
            lastStyledTextHash = currentText.hashValue
            lastStyledLength = (currentText as NSString).length
            lastStyledActiveBounds = LeafspanLiveMarkdownEngine.activeLineBounds(in: currentText, selection: savedSelection)
            lastThemeSignature = themeSignature()
            let liveTheme = makeLiveTheme()
            MacLiveMarkdownStyler.applyLiveStyling(
                to: storage,
                selection: savedSelection,
                theme: liveTheme
            )
            let fallbackFont: NSFont
            if parent.theme.typography.design == .serif,
               let descriptor = NSFont.systemFont(ofSize: parent.fontSize).fontDescriptor.withDesign(.serif),
               let serifFont = NSFont(descriptor: descriptor, size: parent.fontSize) {
                fallbackFont = serifFont
            } else {
                fallbackFont = NSFont.systemFont(ofSize: parent.fontSize)
            }
            let baseParagraph = NSMutableParagraphStyle()
            baseParagraph.lineSpacing = parent.lineSpacing
            baseParagraph.paragraphSpacing = max(4, parent.lineSpacing * 0.65)
            var resolvedTyping: [NSAttributedString.Key: Any] = [
                .font: fallbackFont,
                .foregroundColor: NSColor(parent.theme.ink),
                .paragraphStyle: baseParagraph
            ]
            if storage.length > 0 {
                let sampleIndex = savedSelection.location > 0
                    ? min(savedSelection.location - 1, storage.length - 1)
                    : 0
                let attrs = storage.attributes(at: sampleIndex, effectiveRange: nil)
                if let sampledFont = attrs[.font] as? NSFont, sampledFont.pointSize >= 1.0 {
                    resolvedTyping[.font] = sampledFont
                }
                if let sampledColor = attrs[.foregroundColor] as? NSColor, sampledColor != .clear {
                    resolvedTyping[.foregroundColor] = sampledColor
                }
                if let sampledParagraph = attrs[.paragraphStyle] as? NSParagraphStyle,
                   sampledParagraph.maximumLineHeight == 0 || sampledParagraph.maximumLineHeight >= 1.0 {
                    resolvedTyping[.paragraphStyle] = sampledParagraph
                }
            }
            textView.typingAttributes = resolvedTyping
        }

        private func themeSignature() -> String {
            "\(parent.theme.rawValue)#\(parent.fontSize)#\(parent.lineSpacing)"
        }

        private func makeLiveTheme() -> LeafspanLiveMarkdownTheme {
            let ink = NSColor(parent.theme.ink)
            let link = NSColor(parent.theme.linkColor)
            let codeBg = NSColor(parent.theme.codeBackground)
            return LeafspanLiveMarkdownTheme(
                bodyFontSize: parent.fontSize,
                lineSpacing: parent.lineSpacing,
                useSerifFont: parent.theme.typography.design == .serif,
                inkColor: ink,
                mutedInkColor: ink.withAlphaComponent(0.58),
                syntaxRevealColor: ink.withAlphaComponent(0.38),
                accentColor: link,
                linkColor: link,
                codeBackgroundColor: codeBg,
                codeTextColor: ink,
                highlightBackgroundColor: NSColor.systemYellow.withAlphaComponent(0.28)
            )
        }
    }
}


struct LeafspanAdaptiveMarkdownEditor: View {
    @AppStorage(LeafspanMarkdownEditorEngineMode.userDefaultsKey)
    private var editorEngineModeRaw = LeafspanMarkdownEditorEngineMode.livePreview.rawValue

    @Binding var text: String
    @FocusState.Binding var editorFocused: Bool
    let theme: NotesTheme
    let fontAdjustment: CGFloat
    let lineAdjustment: CGFloat
    let onOpenTags: () -> Void
    let onOpenLink: (URL) -> Bool
    let onConfigureTextView: (NSTextView, NSScrollView) -> Void
    var workspaceRoot: URL? = nil
    var currentNoteURL: URL? = nil

    private var bodySize: CGFloat { theme.typography.bodySize + fontAdjustment }
    private var lineSpacingValue: CGFloat { CGFloat(max(0.08, theme.typography.lineSpacing + lineAdjustment) * 9) }

    var body: some View {
        if LeafspanMarkdownEditorEngineMode.restored(from: editorEngineModeRaw) == .livePreview {
            LiveMarkdownTextEditor(
                text: $text,
                theme: theme,
                fontSize: bodySize,
                lineSpacing: lineSpacingValue,
                onOpenTags: onOpenTags,
                onOpenLink: onOpenLink,
                onConfigureTextView: onConfigureTextView,
                onResolveDroppedFileURLs: { LeafspanDropLinkFormatter.formatDroppedFileLinks($0, relativeTo: currentNoteURL, workspaceRoot: workspaceRoot) },
                workspaceRoot: workspaceRoot,
                currentNoteURL: currentNoteURL
            )
        } else {
            TextEditor(text: $text)
                .focused($editorFocused)
                .font(.system(size: bodySize, design: theme.typography.design))
                .lineSpacing(lineSpacingValue)
                .foregroundColor(theme.ink)
                .tint(theme.linkColor)
                .scrollContentBackground(.hidden)
                .background {
                    EditorTextViewProbe { textView, scrollView in
                        onConfigureTextView(textView, scrollView)
                    }
                    .frame(width: 0, height: 0)
                }
        }
    }
}
