import AppKit
import LeafspanShared

private final class CodeBlockCopyButton: NSButton {
    var codeBody: String = ""
    var blockRange: NSRange = NSRange(location: 0, length: 0)
}

/// Subclassed NSTextView for Typora-style live Markdown editing:
/// - In-place checkbox click toggling (`- [ ]` <-> `- [x]`)
/// - Smart Return/Tab list continuation via `MarkdownSmartEditing`
/// - Rounded fenced code block cards with one-click top-right Copy button
/// - Preserves native UndoManager & IME (`hasMarkedText()`)
final class LiveMarkdownNSTextView: NSTextView {
    var onCheckboxToggled: ((MarkdownEditResult) -> Void)?
    var onResolveDroppedFileURLs: (([URL]) -> String?)?
    var isChineseLocale: Bool = false

    private var codeCopyButtons: [CodeBlockCopyButton] = []
    private var copiedCodeRange: NSRange?
    private var copyResetTask: Task<Void, Never>?
    private var cachedCodeBlocks: [LiveMarkdownFencedCodeBlock] = []
    private var lastCodeBlocksTextHash: Int = 0
    private var lastCodeBlocksLength: Int = -1

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawCodeBlockCards(in: rect)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.size.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged {
            repositionCodeBlockCopyButtons()
        }
    }

    override func layout() {
        super.layout()
        repositionCodeBlockCopyButtons()
    }

    func refreshCodeBlockCopyButtons() {
        let current = string
        let h = current.hashValue
        let len = (current as NSString).length
        if h != lastCodeBlocksTextHash || len != lastCodeBlocksLength {
            lastCodeBlocksTextHash = h
            lastCodeBlocksLength = len
            cachedCodeBlocks = LiveMarkdownCodeBlockExtractor.extract(from: current)
        }
        repositionCodeBlockCopyButtons()
    }

    private func repositionCodeBlockCopyButtons() {
        guard let textStorage, let layoutManager, let textContainer,
              textStorage.length > 0, !cachedCodeBlocks.isEmpty else {
            if !codeCopyButtons.isEmpty {
                codeCopyButtons.forEach { $0.removeFromSuperview() }
                codeCopyButtons.removeAll()
            }
            return
        }

        let origin = textContainerOrigin
        let padding = textContainer.lineFragmentPadding
        let cardWidth = max(0, textContainer.containerSize.width - padding * 2)
        guard cardWidth > 60 else { return }

        var validBlocks: [(LiveMarkdownFencedCodeBlock, NSRect)] = []
        let totalLen = textStorage.length
        for block in cachedCodeBlocks {
            guard block.fullRange.location >= 0,
                  NSMaxRange(block.fullRange) <= totalLen,
                  block.fullRange.length > 0 else { continue }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: block.fullRange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { continue }
            let bounding = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            guard bounding.height > 12 else { continue }
            let cardRect = NSRect(
                x: origin.x + padding,
                y: origin.y + bounding.minY - 4,
                width: cardWidth,
                height: bounding.height + 8
            )
            validBlocks.append((block, cardRect))
        }

        while codeCopyButtons.count > validBlocks.count {
            codeCopyButtons.removeLast().removeFromSuperview()
        }
        while codeCopyButtons.count < validBlocks.count {
            let btn = makeCopyButton()
            addSubview(btn)
            codeCopyButtons.append(btn)
        }

        for (idx, (block, cardRect)) in validBlocks.enumerated() {
            let btn = codeCopyButtons[idx]
            btn.codeBody = block.codeBody
            btn.blockRange = block.fullRange
            let isCopied = copiedCodeRange == block.fullRange
            styleCopyButton(btn, isCopied: isCopied)
            btn.sizeToFit()
            let btnWidth = max(isCopied ? 68 : 56, btn.frame.width + 14)
            let btnHeight: CGFloat = 22
            btn.frame = NSRect(
                x: max(cardRect.minX + 6, cardRect.maxX - btnWidth - 8),
                y: cardRect.minY + 5,
                width: btnWidth,
                height: btnHeight
            )
        }
    }

    private func makeCopyButton() -> CodeBlockCopyButton {
        let btn = CodeBlockCopyButton(title: "", target: self, action: #selector(handleCopyCodeBlock(_:)))
        btn.isBordered = false
        btn.bezelStyle = .inline
        btn.imagePosition = .imageLeading
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.layer?.borderWidth = 0.5
        btn.setAccessibilityIdentifier("leafspan.liveCodeBlock.copy")
        return btn
    }

    private func styleCopyButton(_ btn: CodeBlockCopyButton, isCopied: Bool) {
        let title = isCopied
            ? (isChineseLocale ? "已复制" : "Copied")
            : (isChineseLocale ? "复制" : "Copy")
        let tint: NSColor = isCopied ? .controlAccentColor : .secondaryLabelColor
        let symbolName = isCopied ? "checkmark" : "doc.on.doc"
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(config)
        btn.contentTintColor = tint
        btn.attributedTitle = NSAttributedString(
            string: " " + title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: tint
            ]
        )
        btn.toolTip = isChineseLocale ? "复制代码块" : "Copy code block"
        btn.setAccessibilityTitle(isChineseLocale ? "复制代码块" : "Copy code block")
        btn.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.86).cgColor
        btn.layer?.borderColor = (isCopied ? NSColor.controlAccentColor : NSColor.separatorColor)
            .withAlphaComponent(isCopied ? 0.55 : 0.45).cgColor
    }

    @objc private func handleCopyCodeBlock(_ sender: Any?) {
        guard let btn = sender as? CodeBlockCopyButton else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(btn.codeBody, forType: .string)
        copiedCodeRange = btn.blockRange
        repositionCodeBlockCopyButtons()
        copyResetTask?.cancel()
        copyResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            self?.copiedCodeRange = nil
            self?.repositionCodeBlockCopyButtons()
        }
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
